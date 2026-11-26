import SwiftUI
import UIKit

// Size-driven layout decisions (never device checks), plus the one posture signal the SDK
// offers: `UIHingeInteraction` (iOS 27.1+) reports a hinge's status and angle. It does not
// report where the fold lies in the window, so a half-open device is assumed to fold across
// the middle of its longer side, and layouts keep content off that middle line.

/// The hinge posture of the device showing this view, if it has one.
enum HingePosture: Equatable, Sendable {
    case none, closed, partiallyOpen, fullyOpen
}

private struct HingePostureKey: EnvironmentKey {
    static let defaultValue = HingePosture.none
}

extension EnvironmentValues {
    var hingePosture: HingePosture {
        get { self[HingePostureKey.self] }
        set { self[HingePostureKey.self] = newValue }
    }
}

extension View {
    /// Observes the hinge (where available) and publishes it to the environment below.
    func readsHingePosture() -> some View {
        modifier(HingePostureReader())
    }
}

private struct HingePostureReader: ViewModifier {
    @State private var posture = HingePosture.none

    func body(content: Content) -> some View {
        content
            .environment(\.hingePosture, posture)
            .background {
                if #available(iOS 27.1, *) {
                    HingeObserver(posture: $posture).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
}

@available(iOS 27.1, *)
private struct HingeObserver: UIViewRepresentable {
    @Binding var posture: HingePosture

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        let binding = $posture
        view.addInteraction(UIHingeInteraction { _, update in
            let next: HingePosture
            switch update.hinge?.status {
            case .closed: next = .closed
            case .partiallyOpen: next = .partiallyOpen
            case .fullyOpen: next = .fullyOpen
            default: next = .none
            }
            if binding.wrappedValue != next { binding.wrappedValue = next }
        })
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// How the focus screen arranges itself for the space it has. Pure, so it's unit-tested.
struct FocusLayout: Equatable {
    enum Mode: Equatable {
        /// One column; everything down to the controls fits without scrolling.
        case stacked
        /// Disc and time on the leading half, everything else on the trailing half.
        case sideBySide
        /// Half-open with the fold across the screen: disc on top, controls below.
        case tabletop
    }

    var mode: Mode
    var dial: CGFloat
    var readout: CGFloat
    var mainControl: CGFloat
    var sideControl: CGFloat
    /// Vertical spacing between the stacked pieces.
    var spacing: CGFloat = 18
    /// Room to spare (an iPad-sized pane): the parking lot sits inline next to the subtasks
    /// instead of only behind its button.
    var inlineParkingLot = false

    /// Whether a pane is roomy: an iPad full screen or a large window, never a phone or the
    /// open Duo (951×669 at most). Stacked needs height for the disc, side by side needs width.
    static func isRoomy(width w: CGFloat, height h: CGFloat) -> Bool {
        let wide = w >= 600 && w > h * 1.2
        return wide ? (w >= 1000 && h >= 680) : (w >= 700 && h >= 900)
    }

    static func make(size: CGSize, posture: HingePosture = .none, largeType: Bool = false) -> FocusLayout {
        let w = max(size.width, 1), h = max(size.height, 1)
        let short = h < 700
        let roomy = isRoomy(width: w, height: h)
        var readout: CGFloat = roomy ? 96 : (short ? 60 : 76)
        let main: CGFloat = roomy ? 110 : (h < 600 ? 76 : 96)
        let side: CGFloat = roomy ? 84 : (h < 600 ? 60 : 72)
        let wide = w >= 600 && w > h * 1.2

        if posture == .partiallyOpen && h > w {
            // Fold across the middle: the disc and time fill the top half.
            let half = h / 2
            let dial = clamp(min(half - readout * 1.2 - 48, w - 64), 90, 320)
            return FocusLayout(mode: .tabletop, dial: dial, readout: readout, mainControl: main, sideControl: side)
        }
        if wide || (posture == .partiallyOpen && w > h) {
            // Each pane gets exactly half, so a centred fold falls between them.
            let dial = clamp(min(w / 2 - 64, h - readout * 1.2 - 64), 120, roomy ? 520 : 420)
            return FocusLayout(mode: .sideBySide, dial: dial, readout: readout, mainControl: main, sideControl: side,
                               inlineParkingLot: roomy && posture != .partiallyOpen)
        }
        // Everything above the controls, plus the controls, must fit: the disc gives way.
        if w < 360 { readout = min(readout, 56) }
        let spacing: CGFloat = h < 640 ? 10 : (roomy ? 26 : 18)
        let typeScale: CGFloat = largeType ? 1.35 : 1
        var chrome = (52 + 44 + 34 + 24) * typeScale + readout * 1.15 + main + 28 * typeScale + 6 * spacing + 24
        // Roomy: leave space below the controls for subtasks and the parking lot.
        if roomy { chrome += 220 }
        let dial = clamp(min(h - chrome, w - 56, roomy ? w * 0.6 : .infinity), 80, roomy ? 520 : 270)
        return FocusLayout(mode: .stacked, dial: dial, readout: readout, mainControl: main, sideControl: side,
                           spacing: spacing, inlineParkingLot: roomy)
    }

    private static func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { min(hi, max(lo, v)) }
}

/// The view's size plus how far the screen's horizontal midpoint is from its leading edge
/// (safe-area insets included), so a half-open layout can split exactly where a centred
/// fold would be rather than in the middle of the safe area.
nonisolated struct ContainerMetrics: Equatable, Sendable {
    var size: CGSize
    var screenMidX: CGFloat
    /// The full height including safe-area insets (the window's height for a full-screen view).
    var screenHeight: CGFloat

    init(size: CGSize = CGSize(width: 393, height: 760), screenMidX: CGFloat? = nil) {
        self.size = size
        self.screenMidX = screenMidX ?? size.width / 2
        screenHeight = size.height
    }

    init(_ proxy: GeometryProxy) {
        let insets = proxy.safeAreaInsets
        size = proxy.size
        screenMidX = (proxy.size.width + insets.leading + insets.trailing) / 2 - insets.leading
        screenHeight = proxy.size.height + insets.top + insets.bottom
    }
}

/// Grid columns that add up as the space grows (a minimum card width, not a device check).
enum AdaptiveGrid {
    static func columns(minimum: CGFloat, spacing: CGFloat = 12) -> [GridItem] {
        [GridItem(.adaptive(minimum: minimum), spacing: spacing)]
    }
}

extension View {
    /// Keeps reading content to a comfortable width, centred, on wide screens.
    func readableWidth(_ maxWidth: CGFloat = 620) -> some View {
        frame(maxWidth: maxWidth).frame(maxWidth: .infinity)
    }
}

/// "iPhone" or "iPad", for copy such as "Kept on this iPad". Wording only: layouts never
/// look at the device, only at the space they get.
enum DeviceNoun {
    static let name: String = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    static var this: String { "this \(name)" }
}

extension View {
    /// Pointer hover (iPad trackpad or mouse): a tappable card lifts under the pointer.
    func cardHover(cornerRadius: CGFloat = 24) -> some View {
        contentShape(.hoverEffect, .rect(cornerRadius: cornerRadius, style: .continuous))
            .hoverEffect(.lift)
    }
}
