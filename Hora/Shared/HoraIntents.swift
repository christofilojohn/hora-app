import AppIntents
import Foundation

// Intents shared by Siri/Shortcuts, the widgets, Control Center and the Live Activity.
// All are LiveActivityIntents: they run in the app's process, which may be launched in the
// background for them, so they can start and update the Live Activity.

struct StartFocusIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Start Focus Timer" }
    static var description: IntentDescription { IntentDescription("Starts a Hora focus timer. Leave the label empty to name it later.") }

    @Parameter(title: "Label")
    var label: String?

    @Parameter(title: "Minutes", default: 25, inclusiveRange: (1, 240))
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Focus on \(\.$label) for \(\.$minutes) minutes")
    }

    init() {}

    init(label: String?, minutes: Int) {
        self.label = label
        self.minutes = minutes
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let handler = SessionCommands.resolve()
        let message = try handler.commandStart(label: label ?? "", minutes: Double(minutes), quickStart: false)
        await handler.commandSettle()
        return .result(dialog: "\(message)")
    }
}

struct JustFiveIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Just 5 Minutes" }
    static var description: IntentDescription { IntentDescription("Starts a tiny five-minute timer. Keep going if it clicks.") }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let handler = SessionCommands.resolve()
        let message = try handler.commandStart(label: "", minutes: 5, quickStart: true)
        await handler.commandSettle()
        return .result(dialog: "\(message)")
    }
}

struct TogglePauseIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Pause or Resume Timer" }
    static var description: IntentDescription { IntentDescription("Pauses the running Hora timer, or resumes it if it's paused.") }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let handler = SessionCommands.resolve()
        let message = try handler.commandTogglePause()
        await handler.commandSettle()
        return .result(dialog: "\(message)")
    }
}

/// The Live Activity's Pause/Resume button. Two types because an intent's authentication
/// policy is fixed per type: the activity picks one from `FocusActivityState.lockControl`
/// (Settings → "Pause from Lock Screen"). Neither shows up in Shortcuts or Siri.
struct ActivityPauseIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Pause or Resume Timer" }
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let handler = SessionCommands.resolve()
        _ = try handler.commandTogglePause()
        await handler.commandSettle()
        return .result()
    }
}

struct ActivityPauseAfterUnlockIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Pause or Resume Timer" }
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        try await ActivityPauseIntent().perform()
    }
}

struct SplitIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Start Next Subtask" }
    static var description: IntentDescription { IntentDescription("Closes the current subtask and starts the next one, like a stopwatch lap.") }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let handler = SessionCommands.resolve()
        let message = try handler.commandSplit()
        await handler.commandSettle()
        return .result(dialog: "\(message)")
    }
}

struct FinishIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Finish Timer" }
    static var description: IntentDescription { IntentDescription("Finishes the running Hora session and saves it to your history.") }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let handler = SessionCommands.resolve()
        let message = try handler.commandFinish()
        await handler.commandSettle()
        return .result(dialog: "\(message)")
    }
}

struct ParkThoughtIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Park a Thought" }
    static var description: IntentDescription { IntentDescription("Adds a note to the running session's parking lot, so you can get back to work.") }

    @Parameter(title: "Thought", requestValueDialog: "What's on your mind?")
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Park \(\.$text)")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SessionCommandError.emptyThought }
        let handler = SessionCommands.resolve()
        let message = try handler.commandParkThought(trimmed)
        await handler.commandSettle()
        return .result(dialog: "\(message)")
    }
}

// MARK: - Quick starts

/// One of the user's Quick start chips, offered to widgets, controls and Shortcuts from the
/// shared snapshot the app writes.
struct QuickStartEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Quick Start" }
    static var defaultQuery: QuickStartQuery { QuickStartQuery() }

    var id: UUID
    var entry: QuickStartEntry

    init(entry: QuickStartEntry) {
        id = entry.id
        self.entry = entry
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(entry.title)")
    }
}

struct QuickStartQuery: EntityQuery {
    init() {}

    private func all() -> [QuickStartEntity] {
        let entries = WidgetSnapshotStore.load()?.quickStarts ?? []
        return (entries.isEmpty ? QuickStartList.defaults.entries : entries).map(QuickStartEntity.init)
    }

    func entities(for identifiers: [UUID]) async throws -> [QuickStartEntity] {
        all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [QuickStartEntity] { all() }

    func defaultResult() async -> QuickStartEntity? { all().first }
}

struct StartQuickStartIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "Start Quick Start" }
    static var description: IntentDescription { IntentDescription("Starts one of your Quick start timers.") }

    @Parameter(title: "Quick start")
    var quickStart: QuickStartEntity

    init() {}

    init(entry: QuickStartEntry) {
        quickStart = QuickStartEntity(entry: entry)
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let handler = SessionCommands.resolve()
        let message = try handler.commandStartQuick(quickStart.entry)
        await handler.commandSettle()
        return .result(dialog: "\(message)")
    }
}
