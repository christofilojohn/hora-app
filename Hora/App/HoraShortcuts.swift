import AppIntents

/// Siri phrases and Shortcuts app entries. Each phrase names the app, as Siri requires.
struct HoraShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartFocusIntent(),
            phrases: [
                "Start a focus timer in \(.applicationName)",
                "Start focusing with \(.applicationName)",
                "Start \(.applicationName)",
            ],
            shortTitle: "Start Focus Timer",
            systemImageName: "timer"
        )
        AppShortcut(
            intent: JustFiveIntent(),
            phrases: [
                "Just five minutes with \(.applicationName)",
                "Start five minutes in \(.applicationName)",
            ],
            shortTitle: "Just 5 Minutes",
            systemImageName: "leaf"
        )
        AppShortcut(
            intent: StartQuickStartIntent(),
            phrases: [
                "Start \(\.$quickStart) in \(.applicationName)",
                "Quick start in \(.applicationName)",
            ],
            shortTitle: "Quick Start",
            systemImageName: "bolt"
        )
        AppShortcut(
            intent: TogglePauseIntent(),
            phrases: [
                "Pause \(.applicationName)",
                "Resume \(.applicationName)",
                "Pause my \(.applicationName) timer",
            ],
            shortTitle: "Pause or Resume",
            systemImageName: "playpause"
        )
        AppShortcut(
            intent: FinishIntent(),
            phrases: [
                "Finish my \(.applicationName) timer",
                "Stop \(.applicationName)",
            ],
            shortTitle: "Finish Timer",
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: ParkThoughtIntent(),
            phrases: [
                "Park a thought in \(.applicationName)",
                "Add to the \(.applicationName) parking lot",
            ],
            shortTitle: "Park a Thought",
            systemImageName: "tray.and.arrow.down"
        )
    }
}
