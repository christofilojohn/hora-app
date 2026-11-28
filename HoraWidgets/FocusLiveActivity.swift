import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Lock Screen / banner and Dynamic Island presentations of the running session. All time
/// shown here advances by itself (`Text(timerInterval:)`, `ProgressView(timerInterval:)`);
/// the app only sends an update when something else changes.
struct FocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            LockScreenActivityView(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color(.systemBackground).opacity(0.55))
                .activitySystemActionForegroundColor(Palette.color(context.attributes.hueIndex))
        } dynamicIsland: { context in
            let look = ActivityLook(attributes: context.attributes, state: context.state, isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ActivitySymbol(look: look, size: 40)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(look.statusTitle)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(look.accent)
                            .textCase(.uppercase)
                        Text(context.state.label)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ActivityClock(look: look)
                        .font(.system(.title2, design: .rounded, weight: .semibold).monospacedDigit())
                        .foregroundStyle(look.isPaused ? .secondary : (look.isOvertime ? Palette.overtime : .primary))
                        .frame(width: 84, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        if let subtask = context.state.subtask {
                            Label(subtask, systemImage: "arrow.triangle.branch")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ActivityProgress(look: look)
                        ActivityButtons(look: look, compact: true)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: look.isPaused ? "pause.fill" : (look.isOvertime ? "hourglass" : context.attributes.symbol))
                    .foregroundStyle(look.accent)
                    .accessibilityLabel(look.statusTitle)
            } compactTrailing: {
                ActivityClock(look: look)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(look.accent)
                    .frame(maxWidth: 52)
            } minimal: {
                ActivityRing(look: look)
            }
            .keylineTint(look.accent)
        }
    }
}

/// Everything the views derive from the content state, in one place.
struct ActivityLook {
    let attributes: FocusActivityAttributes
    let state: FocusActivityState
    let isStale: Bool

    var isPaused: Bool { state.phase == .paused }
    /// A running countdown whose stale date (zero) has passed is in overtime even though
    /// no update arrived: the system re-renders it as stale at exactly that moment.
    var isOvertime: Bool { state.clock == .overtime || (state.clock == .countdown && isStale && !isPaused) }
    var hue: Color { Palette.color(attributes.hueIndex) }
    var accent: Color { isPaused ? .secondary : (isOvertime ? Palette.overtime : hue) }

    var statusTitle: String {
        if isPaused { return "Paused" }
        if isOvertime { return state.isBreak ? "Break's up" : (state.isQuickStart ? "5 min done" : "Overtime") }
        return state.isBreak ? "Break" : "Focus"
    }
}

struct ActivitySymbol: View {
    let look: ActivityLook
    var size: CGFloat
    var body: some View {
        Image(systemName: look.isPaused ? "pause.fill" : look.attributes.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(look.isPaused ? AnyShapeStyle(Color.gray.gradient) : AnyShapeStyle(look.accent.gradient)))
            .accessibilityHidden(true)
    }
}

/// The time. Paused: a frozen value. Running: a system timer text that keeps going without
/// updates from the app.
struct ActivityClock: View {
    let look: ActivityLook

    var body: some View {
        let s = look.state
        Group {
            if look.isPaused {
                Text((s.clock == .overtime ? "+" : "") + Format.clock(s.frozenSeconds))
            } else if look.isOvertime || s.clock == .countUp {
                // Counts up from the anchor (when overtime began / the virtual start).
                // Overtime is told by the colour, the hourglass and the "Overtime" title: a
                // "+" can't sit snugly before a timer text, which reserves its widest width.
                Text(timerInterval: s.anchor...s.anchor.addingTimeInterval(24 * 3600), countsDown: false)
            } else {
                // Counts down to zero. Verified on the iOS 26.5 simulator: on the locked Lock
                // Screen `Text(date, style: .timer)` renders coarsely ("<1 minute"), while
                // `Text(timerInterval:)` keeps M:SS, so it's used here even though it stops at
                // 0:00. The stale date (= zero) lets the system switch to the overtime look,
                // and the app sends the overtime state as soon as it runs again.
                Text(timerInterval: Date.now...max(Date.now, s.anchor), countsDown: true)
            }
        }
        .multilineTextAlignment(.trailing)
        .lineLimit(1)
    }
}

struct ActivityProgress: View {
    let look: ActivityLook

    var body: some View {
        let s = look.state
        Group {
            if look.isOvertime || s.clock == .countUp {
                ProgressView(value: 1)
            } else if look.isPaused {
                ProgressView(value: s.frozenCompletion)
            } else if let start = s.progressStart, start < s.anchor {
                // Fills up as the plan gets done (10 of 30 minutes left = two thirds full),
                // and is full when overtime begins. A new view per interval: after a resume
                // or an extension the bar must not carry on from the old one.
                ProgressView(timerInterval: start...s.anchor, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .id(s.anchor)
            } else {
                ProgressView(value: 1)
            }
        }
        .progressViewStyle(.linear)
        .tint(look.accent)
        .labelsHidden()
    }
}

/// The ring in the minimal presentation; it fills up like the bar.
struct ActivityRing: View {
    let look: ActivityLook

    var body: some View {
        let s = look.state
        Group {
            if look.isPaused {
                Image(systemName: "pause.fill").foregroundStyle(.secondary)
            } else if look.isOvertime {
                Image(systemName: "hourglass").foregroundStyle(Palette.overtime)
            } else if let start = s.progressStart, start < s.anchor {
                ProgressView(timerInterval: start...s.anchor, countsDown: false) { EmptyView() } currentValueLabel: {
                    Image(systemName: look.attributes.symbol).font(.system(size: 8, weight: .bold))
                }
                .progressViewStyle(.circular)
                .id(s.anchor)
                .tint(look.accent)
            } else {
                Image(systemName: look.attributes.symbol).foregroundStyle(look.accent)
            }
        }
    }
}

struct ActivityButtons: View {
    let look: ActivityLook
    var compact = false

    private var pauseLabel: some View {
        Label(look.isPaused ? "Resume" : "Pause", systemImage: look.isPaused ? "play.fill" : "pause.fill")
            .frame(maxWidth: .infinity)
    }

    var body: some View {
        HStack(spacing: 8) {
            // Works while locked, or asks for an unlock first: the person's setting.
            Group {
                if look.state.lockControl == true {
                    Button(intent: ActivityPauseIntent()) { pauseLabel }
                } else {
                    Button(intent: ActivityPauseAfterUnlockIntent()) { pauseLabel }
                }
            }
            .tint(look.hue)
            // Never on a break.
            if look.state.showsSplit {
                Button(intent: SplitIntent()) {
                    Label("Split", systemImage: "arrow.triangle.branch")
                        .frame(maxWidth: .infinity)
                }
                .tint(.gray)
            }
            Button(intent: FinishIntent()) {
                Label("Finish", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .tint(.gray)
        }
        .buttonStyle(.bordered)
        .font((compact ? Font.footnote : .subheadline).weight(.semibold))
        .labelStyle(.titleAndIcon)
        .controlSize(compact ? .regular : .large)
    }
}

struct LockScreenActivityView: View {
    let attributes: FocusActivityAttributes
    let state: FocusActivityState
    let isStale: Bool

    var body: some View {
        let look = ActivityLook(attributes: attributes, state: state, isStale: isStale)
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ActivitySymbol(look: look, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(look.statusTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(look.accent)
                        .textCase(.uppercase)
                    Text(state.label)
                        .font(.headline)
                        .lineLimit(1)
                    if let subtask = state.subtask {
                        Label(subtask, systemImage: "arrow.triangle.branch")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                ActivityClock(look: look)
                    .font(.system(size: 32, weight: .semibold, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(look.isPaused ? .secondary : (look.isOvertime ? Palette.overtime : .primary))
                    .frame(width: 112, alignment: .trailing)
            }
            ActivityProgress(look: look)
            ActivityButtons(look: look)
        }
        .padding(16)
        .saturation(look.isPaused ? 0.4 : 1)
    }
}
