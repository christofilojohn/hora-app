import SwiftUI

/// A start that's waiting for the answer to "replace the running timer?".
struct PendingReplace: Identifiable {
    let id = UUID()
    /// What was tapped (the dialog is anchored to it: a popover from it on iPad).
    var source: String
    var request: StartRequest
    var prompt: ReplacePrompt
    var preset: TimerPreset?
}

extension View {
    /// The one compact question when a timer is started while another is active, attached
    /// to the control that was tapped. `confirm` runs the chosen replacement (default:
    /// `AppModel.start(_:replacing:)`).
    func replaceDialog(_ pending: Binding<PendingReplace?>, source: String,
                       confirm: ((PendingReplace, ReplaceMode) -> Void)? = nil) -> some View {
        modifier(ReplaceDialogModifier(pending: pending, source: source, confirm: confirm))
    }
}

private struct ReplaceDialogModifier: ViewModifier {
    @Binding var pending: PendingReplace?
    let source: String
    let confirm: ((PendingReplace, ReplaceMode) -> Void)?
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.confirmationDialog(
            pending?.prompt.title ?? "",
            isPresented: Binding(get: { pending?.source == source }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible,
            presenting: pending
        ) { p in
            Button(p.prompt.finishTitle) { run(p, .finish) }
                .keyboardShortcut(.defaultAction)
            if let discard = p.prompt.discardTitle {
                Button(discard, role: .destructive) { run(p, .discard) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func run(_ p: PendingReplace, _ mode: ReplaceMode) {
        if let confirm {
            confirm(p, mode)
        } else {
            model.start(p.request, replacing: mode, preset: p.preset)
        }
    }
}
