import AppIntents
import Foundation

// Shortcuts actions that run on the watch itself, so they can be put on the Action button
// of an Apple Watch Ultra (Settings → Action Button → Shortcut), run from the Shortcuts
// app or asked of Siri. Like the buttons on screen they only send a command: the iPhone
// stays the source of truth, and a command sent while it is out of reach waits for it.

enum WatchShortcutAction: String {
    /// Start a timer, or finish the one that is running: one button for both.
    case toggle, start, finish, pause
}

@MainActor
enum WatchShortcuts {
    /// Carries out one action and returns what to say about it.
    static func run(_ action: WatchShortcutAction, minutes: Int, store: WatchStore) async -> String {
        await store.waitForPhone()
        let said: String
        switch (action, store.session) {
        case (.toggle, .some), (.finish, .some):
            store.finish()
            said = "Finishing your timer."
        case (.finish, nil):
            return "No timer is running."
        case (.toggle, nil), (.start, nil):
            let start = WatchStart.custom(minutes: minutes)
            store.tap(start)
            said = "Starting \(WatchCustomTimer.label(start.minutes ?? minutes))."
        case (.start, .some(let running)):
            // Asked for by name: replace, as the confirm on screen would after "Finish and start".
            let start = WatchStart.custom(minutes: minutes)
            store.tap(start)
            store.confirmReplace()
            said = "Finishing \(running.state.label) and starting \(WatchCustomTimer.label(start.minutes ?? minutes))."
        case (.pause, .some(let running)):
            store.pauseOrResume()
            said = running.state.isRunning ? "Pausing." : "Resuming."
        case (.pause, nil):
            return "No timer is running."
        }
        await store.waitForReply()
        return store.isWaiting ? "\(said) Waiting for iPhone." : said
    }
}

struct HoraWatchToggleIntent: AppIntent {
    static var title: LocalizedStringResource { "Start or Finish Timer" }
    static var description: IntentDescription {
        IntentDescription("Starts a Hora timer of the chosen length, or finishes the one that is running. Made for the Action button.")
    }
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "Minutes", default: 25, inclusiveRange: (1, 600))
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Start a \(\.$minutes) minute timer, or finish the running one")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(await WatchShortcuts.run(.toggle, minutes: minutes, store: WatchApp.store))")
    }
}

struct HoraWatchStartIntent: AppIntent {
    static var title: LocalizedStringResource { "Start Timer" }
    static var description: IntentDescription {
        IntentDescription("Starts a Hora timer of the chosen length. If a timer is running, it is finished first.")
    }
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "Minutes", default: 25, inclusiveRange: (1, 600))
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Start a \(\.$minutes) minute timer")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(await WatchShortcuts.run(.start, minutes: minutes, store: WatchApp.store))")
    }
}

struct HoraWatchFinishIntent: AppIntent {
    static var title: LocalizedStringResource { "Finish Timer" }
    static var description: IntentDescription { IntentDescription("Finishes the running Hora timer and logs it.") }
    static var openAppWhenRun: Bool { false }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(await WatchShortcuts.run(.finish, minutes: 0, store: WatchApp.store))")
    }
}

struct HoraWatchPauseIntent: AppIntent {
    static var title: LocalizedStringResource { "Pause or Resume Timer" }
    static var description: IntentDescription { IntentDescription("Pauses the running Hora timer, or resumes it if it's paused.") }
    static var openAppWhenRun: Bool { false }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(await WatchShortcuts.run(.pause, minutes: 0, store: WatchApp.store))")
    }
}

struct HoraWatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: HoraWatchToggleIntent(),
            phrases: [
                "Start or finish my \(.applicationName) timer",
                "Toggle \(.applicationName)",
            ],
            shortTitle: "Start or Finish",
            systemImageName: "timer"
        )
        AppShortcut(
            intent: HoraWatchStartIntent(),
            phrases: ["Start a \(.applicationName) timer"],
            shortTitle: "Start Timer",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: HoraWatchFinishIntent(),
            phrases: ["Finish my \(.applicationName) timer"],
            shortTitle: "Finish Timer",
            systemImageName: "checkmark"
        )
        AppShortcut(
            intent: HoraWatchPauseIntent(),
            phrases: ["Pause my \(.applicationName) timer", "Resume my \(.applicationName) timer"],
            shortTitle: "Pause or Resume",
            systemImageName: "pause.fill"
        )
    }
}
