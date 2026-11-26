import SwiftUI

/// Hold-to-talk dictation into a text binding. Spoken text is appended to whatever was
/// already there. Falls back gracefully: if dictation can't run, it says why and the
/// keyboard keeps working.
struct MicButton: View {
    @Binding var text: String
    var tint: Color = .accentColor
    var size: CGFloat = 40

    @Environment(SpeechService.self) private var speech
    @Environment(AppModel.self) private var model
    @State private var id = UUID()
    @State private var base = ""
    @State private var pressing = false
    @State private var showProblem = false

    private var isMine: Bool { speech.ownerID == id }
    private var listening: Bool { isMine && speech.isListening }

    var body: some View {
        ZStack {
            Circle()
                .fill(listening ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(tint.opacity(0.15)))
            if listening {
                Circle()
                    .stroke(tint.opacity(0.5), lineWidth: 3)
                    .scaleEffect(1.35)
                    .opacity(0.8)
                    .phaseAnimator([false, true]) { view, phase in
                        view.scaleEffect(phase ? 1.15 : 0.95).opacity(phase ? 0.2 : 0.7)
                    } animation: { _ in .easeInOut(duration: 0.8) }
            }
            Image(systemName: listening ? "waveform" : "mic.fill")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(listening ? .white : tint)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in if !pressing { begin() } }
                .onEnded { _ in end() }
        )
        .sensoryFeedback(.impact(weight: .light), trigger: listening)
        .onChange(of: speech.transcript) { _, t in
            guard isMine, !t.isEmpty else { return }
            let trimmedBase = base.trimmingCharacters(in: .whitespaces)
            text = trimmedBase.isEmpty ? t : trimmedBase + " " + t
        }
        .onChange(of: speech.status) { _, status in
            if isMine, case .unavailable = status { showProblem = true }
        }
        .popover(isPresented: $showProblem) {
            if case .unavailable(let message) = speech.status {
                Text(message)
                    .font(.callout)
                    .padding()
                    .frame(maxWidth: 280)
                    .presentationCompactAdaptation(.popover)
                    .onDisappear { speech.clearError() }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(listening ? "Stop dictation" : "Dictate")
        .accessibilityHint("Hold and speak. Text is recognised on \(DeviceNoun.this) only.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            if listening { end() } else { begin(); pressing = false }
        }
    }

    private func begin() {
        pressing = true
        base = text
        Task {
            await speech.start(owner: id)
            // Released while permissions were being asked: don't keep listening.
            if !pressing && speech.isListening && isMine && !UIAccessibility.isVoiceOverRunning { speech.stop() }
        }
    }

    private func end() {
        pressing = false
        if isMine {
            let wasListening = speech.isListening
            speech.stop()
            // Explained after the first real dictation, not in the middle of it.
            if wasListening { model.explainers.trigger(.dictation) }
        }
    }
}
