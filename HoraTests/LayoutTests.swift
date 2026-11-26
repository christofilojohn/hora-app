import CoreGraphics
import Testing
@testable import Hora

/// The focus screen's layout decisions, checked at the sizes that matter. Rendering isn't
/// snapshotted; these assert the arithmetic that keeps the controls on screen.
@Suite("Adaptive focus layout")
struct LayoutTests {
    /// Height used down to the bottom of the controls in the stacked layout.
    private func stackedHeightToControls(_ l: FocusLayout, largeType: Bool = false) -> CGFloat {
        let typeScale: CGFloat = largeType ? 1.35 : 1
        return (52 + 44 + 34 + 24) * typeScale + l.readout * 1.15 + l.dial + l.mainControl + 28 * typeScale + 6 * l.spacing + 24
    }

    @Test(arguments: [
        CGSize(width: 320, height: 548),   // iPhone SE-class, safe area removed
        CGSize(width: 393, height: 759),   // iPhone 17 Pro portrait
        CGSize(width: 390, height: 600),   // closed foldable, safe area removed
        CGSize(width: 568, height: 300),   // landscape small phone: falls back to stacked scroll
    ])
    func controlsAlwaysFitWithoutScrollingWhenStacked(size: CGSize) {
        let l = FocusLayout.make(size: size)
        guard l.mode == .stacked else { return }
        if size.height >= 500 {
            #expect(stackedHeightToControls(l) <= size.height + 0.5, "Pause stays on screen at \(size)")
        }
        #expect(l.dial >= 80 && l.dial <= min(270, size.width))
    }

    @Test func largeTextShrinksTheDiscFirst() {
        let normal = FocusLayout.make(size: CGSize(width: 393, height: 700))
        let large = FocusLayout.make(size: CGSize(width: 393, height: 700), largeType: true)
        #expect(large.dial < normal.dial)
        #expect(stackedHeightToControls(large, largeType: true) <= 700.5)
    }

    @Test func wideAndShortGoesSideBySide() {
        let l = FocusLayout.make(size: CGSize(width: 880, height: 640))
        #expect(l.mode == .sideBySide)
        #expect(l.dial <= 640 - l.readout * 1.2 - 64 + 0.5, "disc sized from height")
        #expect(FocusLayout.make(size: CGSize(width: 393, height: 759)).mode == .stacked)
    }

    @Test func halfOpenKeepsContentOffTheFold() {
        let tall = FocusLayout.make(size: CGSize(width: 640, height: 880), posture: .partiallyOpen)
        #expect(tall.mode == .tabletop)
        #expect(tall.dial + tall.readout * 1.2 + 48 <= 440 + 0.5, "disc and time fit the top half")
        let wide = FocusLayout.make(size: CGSize(width: 880, height: 640), posture: .partiallyOpen)
        #expect(wide.mode == .sideBySide)
        #expect(wide.dial <= 880 / 2 - 64 + 0.5)
    }
}

/// iPad-sized panes: a bigger disc and the parking lot inline, while phones and the open
/// Duo keep their layouts.
@Suite("Adaptive focus layout, iPad sizes")
struct RoomyLayoutTests {
    // Full-screen safe areas: 13" and 11" iPad Pro, iPad mini, portrait and landscape.
    nonisolated static let portraits = [CGSize(width: 1032, height: 1332), CGSize(width: 834, height: 1150), CGSize(width: 744, height: 1089)]
    nonisolated static let landscapes = [CGSize(width: 1376, height: 988), CGSize(width: 1210, height: 790), CGSize(width: 1133, height: 700)]

    @Test(arguments: portraits)
    func iPadPortraitStacksWithABigDiscThatStillFits(size: CGSize) {
        let l = FocusLayout.make(size: size)
        #expect(l.mode == .stacked)
        #expect(l.inlineParkingLot)
        #expect(l.dial > 270, "bigger than the phone cap")
        #expect(l.dial <= size.width * 0.6 + 0.5)
        let toControls = (52 + 44 + 34 + 24) + l.readout * 1.15 + l.dial + l.mainControl + 28 + 6 * l.spacing + 24
        #expect(toControls + 220 <= size.height + 0.5, "controls plus room for subtasks stay on screen at \(size)")
    }

    @Test(arguments: landscapes)
    func iPadLandscapeGoesSideBySideWithTheParkingLotInline(size: CGSize) {
        let l = FocusLayout.make(size: size)
        #expect(l.mode == .sideBySide)
        #expect(l.inlineParkingLot)
        #expect(l.dial <= size.width / 2 - 64 + 0.5)
        #expect(l.dial + l.readout * 1.2 + 64 <= size.height + 0.5, "disc and time fit the height")
    }

    @Test func largeTextOnIPadStillFits() {
        let size = CGSize(width: 834, height: 1150)
        let l = FocusLayout.make(size: size, largeType: true)
        let toControls = (52 + 44 + 34 + 24) * 1.35 + l.readout * 1.15 + l.dial + l.mainControl + 28 * 1.35 + 6 * l.spacing + 24
        #expect(toControls + 220 <= size.height + 0.5)
    }

    @Test(arguments: [
        CGSize(width: 393, height: 759),   // iPhone 17 Pro
        CGSize(width: 440, height: 860),   // iPhone Pro Max
        CGSize(width: 951, height: 669),   // open Duo, wide
        CGSize(width: 669, height: 951),   // open Duo, tall
        CGSize(width: 500, height: 1300),  // narrow iPad window (Split View)
    ])
    func phonesDuoAndNarrowWindowsKeepTheirLayout(size: CGSize) {
        let l = FocusLayout.make(size: size)
        #expect(!l.inlineParkingLot)
        if l.mode == .stacked { #expect(l.dial <= 270) } else { #expect(l.dial <= 420) }
        #expect(FocusLayout.make(size: size, posture: .partiallyOpen).inlineParkingLot == false)
    }
}
