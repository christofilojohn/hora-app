import SwiftUI
import UIKit

/// Whether any text field or text view is being edited, so the plain Space shortcut stands
/// aside while typing (a key command would otherwise swallow the space).
@Observable
final class TextEntryMonitor {
    private(set) var isEditing = false
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    init() {
        let names: [(Notification.Name, Bool)] = [
            (UITextField.textDidBeginEditingNotification, true),
            (UITextField.textDidEndEditingNotification, false),
            (UITextView.textDidBeginEditingNotification, true),
            (UITextView.textDidEndEditingNotification, false),
        ]
        for (name, editing) in names {
            tasks.append(Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: name) {
                    self?.isEditing = editing
                }
            })
        }
    }
}

/// Hardware keyboard shortcuts (iPad, or any device with a keyboard). They appear in the
/// iPadOS menu bar and the ⌘-hold overlay.
struct HoraCommands: Commands {
    let model: AppModel
    let typing: TextEntryMonitor

    var body: some Commands {
        CommandMenu("Timer") {
            Button("New Timer") { model.requestNewTimer() }
                .keyboardShortcut("n")
                .disabled(model.showFocus || model.summary != nil)
            Divider()
            Button(model.controller.state?.isPaused == true ? "Resume" : "Pause") {
                model.controller.togglePause()
                Haptics.tap()
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!model.controller.hasActiveSession || typing.isEditing)
            Button("Split") {
                model.controller.split()
                Haptics.tap()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(!model.controller.hasActiveSession)
            Button(model.showFocus ? "Minimise Timer" : "Show Timer") { model.showFocus.toggle() }
                .keyboardShortcut("f")
                .disabled(!model.controller.hasActiveSession)
        }
        CommandGroup(before: .toolbar) {
            Button("Timers") { model.selectedTab = .timers }.keyboardShortcut("1")
                .disabled(model.showFocus)
            Button("Insights") { model.selectedTab = .insights }.keyboardShortcut("2")
                .disabled(model.showFocus)
            Button("Settings") { model.selectedTab = .settings }.keyboardShortcut("3")
                .disabled(model.showFocus)
        }
    }
}
