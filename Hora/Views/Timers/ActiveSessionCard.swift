import SwiftUI

/// The running session, pinned at the top of Timers: the shrinking disc, the time as the
/// hero, a state pill, and pause/finish right on the card. Tapping anywhere else opens the
/// large timer. Only the disc and the time tick (TimelineView); the rest re-renders on
/// state changes alone.
struct ActiveSessionCard: View {
    let state: SessionState

    @Environment(AppModel.self) private var model
    @Environment(SessionController.self) private var controller
    @State private var confirmFinish = false
    @State private var width: CGFloat = 360

    /// Full-width card: on a wide pane (iPad) everything scales up together so it doesn't
    /// look stretched. Driven by the card's own width, never the device.
    private var metrics: ActiveCardMetrics { ActiveCardMetrics(width: width) }

    private var phase: CardPhase {
        if state.isPaused { return .paused }
        return controller.isInOvertime ? .overtime : .running
    }

    private var base: Color { phase == .overtime ? Palette.overtime : Palette.color(state.hueIndex) }

    var body: some View {
        let m = metrics
        HStack(spacing: m.spacing) {
            Button {
                model.showFocus = true
            } label: {
                HStack(spacing: m.spacing) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        CardDial(state: state, now: context.date, phase: phase)
                    }
                    .frame(width: m.dial, height: m.dial)

                    VStack(alignment: .leading, spacing: m.wide ? 6 : 4) {
                        StatePill(phase: phase, isBreak: state.isBreakSession)
                        TimelineView(.periodic(from: .now, by: 0.5)) { context in
                            Text(timeText(context.date))
                                .font(.system(size: m.time, weight: .semibold, design: .rounded).monospacedDigit())
                                .contentTransition(.numericText(countsDown: phase == .running && state.isCountdown))
                                .minimumScaleFactor(0.6)
                                .lineLimit(1)
                        }
                        HStack(spacing: 5) {
                            Text(state.displayLabel)
                                .font(m.wide ? .title3.weight(.semibold) : .subheadline.weight(.semibold))
                                .lineLimit(1)
                            if state.isPrivateSession { PrivateGlyph(color: .white) }
                        }
                        .opacity(0.9)
                        if let subtask = state.currentSubtaskTitle {
                            Label(subtask, systemImage: "arrow.triangle.branch")
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                                .opacity(0.8)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(CardPressStyle())
            .hoverEffect(.highlight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)
            .accessibilityHint("Opens the large timer")
            .accessibilityIdentifier("activeCard")

            let buttons = Group {
                CardButton(symbol: state.isRunning ? "pause.fill" : "play.fill", tint: base, size: m.button) {
                    controller.togglePause()
                    Haptics.tap()
                }
                .accessibilityLabel(state.isRunning ? "Pause" : "Resume")
                .accessibilityIdentifier("activeCard.pause")
                CardButton(symbol: "checkmark", tint: base, size: m.button) {
                    confirmFinish = true
                }
                .accessibilityLabel("Finish")
                .accessibilityIdentifier("activeCard.finish")
            }
            if m.wide {
                HStack(spacing: 14) { buttons }
            } else {
                VStack(spacing: 12) { buttons }
            }
        }
        .foregroundStyle(.white)
        .padding(m.padding)
        .frame(maxWidth: .infinity, minHeight: m.minHeight)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(CardBackground(color: base, calm: phase == .paused))
        .clipShape(.rect(cornerRadius: m.wide ? 32 : 28, style: .continuous))
        .shadow(color: base.opacity(phase == .paused ? 0.15 : 0.35), radius: 16, y: 8)
        .animation(.spring(duration: 0.5), value: phase)
        .sensoryFeedback(.selection, trigger: phase)
        .confirmationDialog("Finish this session?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Finish") {
                Haptics.finish()
                model.finishActiveSession()
            }
            Button("Keep going", role: .cancel) {}
        }
    }

    private func timeText(_ now: Date) -> String {
        if let r = state.remaining(at: now) {
            return r > 0 ? Format.clock(r) : "+" + Format.clock(-r)
        }
        return Format.clock(state.focused(at: now))
    }

    private var accessibilitySummary: String {
        let now = Date.now
        let time: String
        if let r = state.remaining(at: now) {
            time = r > 0 ? "\(Format.spoken(r)) left" : "\(Format.spoken(-r)) over"
        } else {
            time = "\(Format.spoken(state.focused(at: now))) so far"
        }
        var parts = [state.displayLabel, phase.title(isBreak: state.isBreakSession), time]
        if let subtask = state.currentSubtaskTitle { parts.append("part: \(subtask)") }
        return parts.joined(separator: ", ")
    }
}

enum CardPhase: Equatable {
    case running, paused, overtime

    func title(isBreak: Bool) -> String {
        switch self {
        case .running: isBreak ? "On a break" : "Running"
        case .paused: "Paused"
        case .overtime: "Overtime"
        }
    }

    var symbol: String {
        switch self {
        case .running: "play.fill"
        case .paused: "pause.fill"
        case .overtime: "hourglass"
        }
    }
}

private struct StatePill: View {
    let phase: CardPhase
    let isBreak: Bool

    var body: some View {
        Label(phase.title(isBreak: isBreak), systemImage: phase.symbol)
            .font(.caption.weight(.bold))
            .textCase(.uppercase)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(.white.opacity(phase == .paused ? 0.18 : 0.26)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.3), lineWidth: 0.5))
            .contentTransition(.symbolEffect(.replace))
    }
}

/// The shrinking-disc motif in miniature; an overtime ring past zero.
private struct CardDial: View {
    let state: SessionState
    let now: Date
    let phase: CardPhase

    var body: some View {
        ZStack {
            Circle().fill(.white.opacity(0.22))
            if phase == .overtime, let planned = state.plannedDuration {
                Circle()
                    .trim(from: 0, to: max(0.02, (state.overtime(at: now) / planned).truncatingRemainder(dividingBy: 1)))
                    .stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(4)
                Image(systemName: "hourglass.bottomhalf.filled").font(.title2.weight(.semibold))
            } else {
                PieWedge(fraction: state.isCountdown ? state.remainingFraction(at: now)
                         : state.focused(at: now).truncatingRemainder(dividingBy: 3600) / 3600)
                    .fill(.white.opacity(0.92))
                    .padding(7)
                    .animation(.linear(duration: 1), value: now)
                Circle().fill(.white).frame(width: 9, height: 9)
                    .shadow(color: .black.opacity(0.2), radius: 1)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct CardBackground: View {
    let color: Color
    let calm: Bool

    var body: some View {
        ZStack {
            Rectangle().fill(color.gradient)
            LinearGradient(colors: [.white.opacity(0.22), .clear, .black.opacity(0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(0.25), .clear], center: .topLeading, startRadius: 0, endRadius: 220)
        }
        .saturation(calm ? 0.35 : 1)
        .brightness(calm ? -0.05 : 0)
    }
}

/// Sizes for the pinned card, from its width. Pure, so it's unit-tested.
struct ActiveCardMetrics: Equatable {
    var wide: Bool
    var dial: CGFloat
    var time: CGFloat
    var button: CGFloat
    var spacing: CGFloat
    var padding: CGFloat
    var minHeight: CGFloat

    init(width: CGFloat) {
        wide = width >= 560
        if wide {
            // Grows gently with width, capped so a 13" iPad doesn't get a billboard.
            let t = min(1, (width - 560) / 440)
            dial = 104 + 24 * t
            time = 54 + 10 * t
            button = 60
            spacing = 22
            padding = 22
            minHeight = 168
        } else {
            dial = 76
            time = 40
            button = 50
            spacing = 16
            padding = 18
            minHeight = 168
        }
    }
}

private struct CardButton: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 50
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(size > 54 ? .title2.weight(.bold) : .title3.weight(.bold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(Circle().fill(.white))
                .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
        }
        .buttonStyle(CardPressStyle())
    }
}

private struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}
