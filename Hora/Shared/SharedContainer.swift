import Foundation

/// The App Group shared by the app and its widget extension. Holds only the active-session
/// JSON and a tiny widget snapshot; the SwiftData store stays in the app's own container.
nonisolated enum SharedContainer {
    static let appGroupID = "group.eu.aquark.hora"

    /// Nil when the App Group isn't available (not provisioned); callers fall back to the
    /// app's own container and widgets simply show their placeholder.
    static func directory(fileManager: FileManager = .default) -> URL? {
        if let url = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) { return url }
        #if targetEnvironment(simulator)
        // Unsigned simulator builds (no development team) get no App Group entitlement. The
        // simulator doesn't sandbox file paths, so share a folder in the simulated device's
        // data directory instead; that keeps widgets testable without signing.
        if let root = ProcessInfo.processInfo.environment["SIMULATOR_SHARED_RESOURCES_DIRECTORY"] {
            let url = URL(fileURLWithPath: root).appendingPathComponent("Library/Shared/\(appGroupID)", isDirectory: true)
            if (try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)) != nil { return url }
        }
        #endif
        return nil
    }
}
