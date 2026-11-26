import SwiftUI
import UIKit

// MARK: - Card

/// One idea per card: a big picture made from the app's motifs, a headline, a line or two,
/// one button.
struct ExplainerCard: View {
    let presentation: ExplainerCenter.Presentation
    let primary: () -> Void
    let close: () -> Void

    private var explainer: Explainer { presentation.explainer }
    private var color: Color { Palette.color(explainer.hue) }

    @State private var topBarHeight: CGFloat = 44
    @State private var bottomBarHeight: CGFloat = 50

    var body: some View {
        VStack(spacing: 24) {
            HStack {
                Spacer()
                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityIdentifier("explainer.close")
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topBarHeight = $0 }
            Spacer(minLength: 0).layoutPriority(-1)
            // Picture and words, centred in the whole card: the bars above and below differ
            // in height, so the shorter side gets the difference as padding.
            VStack(spacing: 24) {
                ExplainerArtView(art: explainer.art, color: color)
                    .frame(minWidth: 90, maxWidth: 220, minHeight: 90, maxHeight: 220)
                    .aspectRatio(1, contentMode: .fit)
                    .accessibilityHidden(true)
                VStack(spacing: 12) {
                    Text(explainer.title)
                        .font(.largeTitle.bold())
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("explainer.title")
                    Text(explainer.body)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, max(0, bottomBarHeight - topBarHeight))
            .padding(.bottom, max(0, topBarHeight - bottomBarHeight))
            Spacer(minLength: 0).layoutPriority(-1)
            VStack(spacing: 24) {
                Button(action: primary) {
                    Text(explainer.action?.title ?? "Got it")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(color)
                .accessibilityIdentifier("explainer.primary")
                if explainer.action != nil {
                    Button("Not now", action: close)
                        .font(.body.weight(.medium))
                        .accessibilityIdentifier("explainer.notNow")
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomBarHeight = $0 }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 20)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(colors: [color.opacity(0.28), Color(.systemBackground)], startPoint: .top, endPoint: .center)
                .background(Color(.systemBackground))
                .ignoresSafeArea()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("explainer.\(explainer.id.rawValue)")
    }
}

struct ExplainerArtView: View {
    let art: Explainer.Art
    let color: Color
    @State private var start = Date.now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            art(side: side)
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func art(side: CGFloat) -> some View {
        switch art {
        case .shrinkingDisc:
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                let t = context.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 6)
                disc(fraction: reduceMotion ? 0.7 : (t < 5 ? 1 - t / 5 : t - 5), side: side)
            }
        case .overtimeRing:
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                let t = context.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 5) / 5
                ZStack {
                    Circle().fill(color.opacity(0.12))
                    Circle()
                        .trim(from: 0, to: reduceMotion ? 0.6 : max(0.01, t))
                        .stroke(Palette.overtime.gradient, style: StrokeStyle(lineWidth: side * 0.07, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(side * 0.04)
                    Image(systemName: "hourglass.bottomhalf.filled")
                        .font(.system(size: side * 0.3, weight: .medium))
                        .foregroundStyle(Palette.overtime)
                }
            }
        case .splitDisc:
            // Same medallion as the symbol cards; the glyph is a lap ring: one session as
            // three parts, the current one brightest, with a split mark at the top.
            ZStack {
                Circle().fill(color.opacity(0.14))
                Circle().fill(color.gradient).padding(side * 0.16)
                SplitGlyph(lineWidth: side * 0.072)
                    .frame(width: side * 0.36, height: side * 0.36)
            }
        case .symbol(let name):
            ZStack {
                Circle().fill(color.opacity(0.14))
                Circle().fill(color.gradient).padding(side * 0.16)
                Image(systemName: name)
                    .font(.system(size: side * 0.3, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
    }

    private func disc(fraction: Double, side: CGFloat) -> some View {
        ZStack {
            Circle().fill(color.opacity(0.12))
            PieWedge(fraction: fraction).fill(color.gradient).padding(side * 0.06)
            Circle().fill(.background).frame(width: side * 0.08, height: side * 0.08)
        }
    }
}

/// White lap ring: three arcs with even gaps (a 1:0.7:0.45 split) and a centre dot, drawn
/// at the weight of a semibold SF Symbol so it sits with the other medallions.
private struct SplitGlyph: View {
    let lineWidth: CGFloat

    var body: some View {
        let parts: [(from: Double, to: Double, opacity: Double)] = [
            (0.0, 0.42, 1), (0.42, 0.72, 0.82), (0.72, 1.0, 0.64),
        ]
        let gap = 0.045
        ZStack {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                Circle()
                    .trim(from: p.from + gap / 2, to: p.to - gap / 2)
                    .stroke(.white.opacity(p.opacity), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Circle().fill(.white).frame(width: lineWidth * 1.15, height: lineWidth * 1.15)
        }
        .padding(lineWidth / 2)
    }
}

// MARK: - Host

/// Shows the current explainer above everything (sheets and the full-screen timer
/// included) in its own window, so cards never fight SwiftUI presentations. The window
/// lets touches through whenever no card is showing.
@MainActor
final class ExplainerOverlay {
    private var window: PassthroughWindow?
    private var hideTask: Task<Void, Never>?

    func install(model: AppModel) {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let w = PassthroughWindow(windowScene: scene)
        w.windowLevel = .alert - 1
        w.backgroundColor = .clear
        let host = UIHostingController(rootView: ExplainerHostView().environment(model))
        host.view.backgroundColor = .clear
        w.rootViewController = host
        window = w
        observe(model)
    }

    /// Watches the presenter from outside SwiftUI: a hidden window's views don't update.
    private func observe(_ model: AppModel) {
        let showing = withObservationTracking {
            model.explainers.current != nil
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe(model) }
        }
        setShowing(showing)
    }

    /// The window only exists on screen (and only takes touches) while a card is up.
    private func setShowing(_ showing: Bool) {
        hideTask?.cancel()
        guard let window else { return }
        if showing {
            window.passesThrough = false
            window.isHidden = false
        } else {
            window.passesThrough = true
            hideTask = Task { [weak window] in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                window?.isHidden = true
            }
        }
    }
}

final class PassthroughWindow: UIWindow {
    var passesThrough = true

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        passesThrough ? nil : super.hitTest(point, with: event)
    }
}

private struct ExplainerHostView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            if let p = model.explainers.current {
                ExplainerCard(presentation: p) {
                    model.performExplainerAction(p.explainer)
                } close: {
                    model.dismissExplainer()
                }
                .id(p.id)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.45), value: model.explainers.current)
    }
}

// MARK: - Learn

/// Settings → Learn: every explainer, any time, plus the introduction.
struct LearnView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Button {
                    model.showIntro = true
                } label: {
                    HStack(spacing: 14) {
                        BrandMark(fraction: BrandMark.launchFraction).frame(width: 44, height: 44)
                        Text("Replay introduction").font(.headline)
                        Spacer()
                        Image(systemName: "play.fill").foregroundStyle(.tint)
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("learn.intro")

                ForEach(Explainer.Group.allCases, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group.rawValue).font(.headline)
                        LazyVGrid(columns: AdaptiveGrid.columns(minimum: 150), spacing: 12) {
                            // The watch card only where an Apple Watch can pair (iPhone).
                            ForEach(ExplainerCatalogue.group(group).filter { $0.id != .watch || (WatchLink.shipsWatchApp && UIDevice.current.userInterfaceIdiom == .phone) }) { e in
                                Button {
                                    model.explainers.replay(e.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 10) {
                                        ExplainerArtView(art: e.art, color: Palette.color(e.hue))
                                            .frame(width: 48, height: 48)
                                        Text(e.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .multilineTextAlignment(.leading)
                                            .lineLimit(2, reservesSpace: true)
                                    }
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(HueCardBackground(color: Palette.color(e.hue)))
                                }
                                .buttonStyle(.plain)
                                .cardHover()
                                .accessibilityIdentifier("learn.\(e.id.rawValue)")
                            }
                        }
                    }
                }
            }
            .padding()
            .readableWidth(900)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Learn")
    }
}
