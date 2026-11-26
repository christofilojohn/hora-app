import Foundation

/// What App Intents (Siri, Shortcuts, widget and Live Activity buttons, Control Center) can
/// ask Hora to do. The app installs its `AppModel` as the handler at launch, so intents
/// drive the same `SessionController` the UI uses, with archiving, the Live Activity,
/// notifications and the widget snapshot all following.
///
/// The intents are `LiveActivityIntent`s, which the system runs in the app's process (and
/// launches the app in the background for if needed). If one ever runs somewhere without
/// the app model, the fallback edits the shared active-session file directly; the app picks
/// that up the next time it becomes active.
@MainActor
protocol SessionCommandHandling: AnyObject {
    func commandStart(label: String, minutes: Double?, quickStart: Bool) throws -> String
    func commandStartQuick(_ entry: QuickStartEntry) throws -> String
    /// Starts a timer card by id (the Apple Watch's card list).
    func commandStartCard(_ id: UUID) throws -> String
    func commandTogglePause() throws -> String
    func commandSplit() throws -> String
    func commandFinish() throws -> String
    func commandParkThought(_ text: String) throws -> String
    /// Waits until the change is on disk and on screen (Live Activity, widgets).
    func commandSettle() async
}

nonisolated enum SessionCommandError: Error, Equatable, CustomLocalizedStringResourceConvertible {
    case noActiveSession
    case alreadyRunning(String)
    case emptyThought
    case unknownTimer

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noActiveSession: "There's no Hora timer running."
        case .alreadyRunning(let label): "“\(label)” is already running. Finish it first."
        case .emptyThought: "There was nothing to park."
        case .unknownTimer: "That timer isn't in Hora any more."
        }
    }
}

@MainActor
enum SessionCommands {
    static var handler: (any SessionCommandHandling)?

    static func resolve() -> any SessionCommandHandling {
        handler ?? FileSessionCommands()
    }
}

/// Fallback: works on the shared active-session file without the app's model.
@MainActor
final class FileSessionCommands: SessionCommandHandling {
    private let controller: SessionController

    init(store: any ActiveSessionPersisting = FileActiveSessionStore()) {
        controller = SessionController(store: store)
    }

    func commandStart(label: String, minutes: Double?, quickStart: Bool) throws -> String {
        if let s = controller.state, !s.isFinished { throw SessionCommandError.alreadyRunning(s.publicLabel) }
        guard controller.start(label: label, plannedMinutes: minutes, hueIndex: quickStart ? 7 : 3,
                               symbol: quickStart ? "leaf" : "timer", isQuickStart: quickStart) != nil else {
            throw SessionCommandError.noActiveSession
        }
        return "Started."
    }

    func commandStartQuick(_ entry: QuickStartEntry) throws -> String {
        if let s = controller.state, !s.isFinished { throw SessionCommandError.alreadyRunning(s.publicLabel) }
        controller.start(label: entry.label, plannedMinutes: entry.minutes.map(Double.init), hueIndex: entry.hueIndex,
                         symbol: entry.symbol, categoryID: entry.categoryID)
        return "Started."
    }

    /// Cards live in the app's store, which this fallback never opens.
    func commandStartCard(_ id: UUID) throws -> String {
        throw SessionCommandError.unknownTimer
    }

    func commandTogglePause() throws -> String {
        guard controller.hasActiveSession else { throw SessionCommandError.noActiveSession }
        controller.togglePause()
        return controller.state?.isRunning == true ? "Resumed." : "Paused."
    }

    func commandSplit() throws -> String {
        guard controller.hasActiveSession else { throw SessionCommandError.noActiveSession }
        controller.split()
        return "Started the next part."
    }

    func commandFinish() throws -> String {
        guard controller.hasActiveSession else { throw SessionCommandError.noActiveSession }
        controller.finish()
        return "Finished."
    }

    func commandParkThought(_ text: String) throws -> String {
        guard controller.hasActiveSession else { throw SessionCommandError.noActiveSession }
        controller.addNote(text)
        return "Parked."
    }

    func commandSettle() async {
        controller.flushPersistence()
    }
}
