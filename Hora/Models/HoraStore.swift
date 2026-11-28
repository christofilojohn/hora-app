import Foundation
import SwiftData

/// Where the SwiftData store lives and how it is opened.
///
/// Sync is decided at launch from the user's setting: the same on-disk store is opened with
/// or without CloudKit mirroring. Turning sync on while running opens it a second time
/// with CloudKit (`AppModel.turnOnSyncNow`); turning it off waits for the next launch. Opening the store never crashes: CloudKit falls back to a
/// local store, a local failure falls back to an in-memory one, and the reason is kept so
/// Settings can say what happened.
enum HoraStore {
    enum Mode: Equatable {
        case local
        case cloudKit(containerID: String)
        /// Last resort when the store file couldn't be opened at all.
        case inMemory
    }

    /// Why sync isn't running although the user asked for it.
    enum SyncProblem: Equatable {
        /// This build has no iCloud container configured (`HoraCloudKitContainer` is empty).
        case notConfigured
        /// The build wasn't signed with the iCloud entitlement (no team, or a team without
        /// iCloud). CloudKit is never touched then: it would terminate the app.
        case notEntitled
        /// No iCloud account (or iCloud unavailable) on this device right now.
        case noAccount
        /// The last attempt to start CloudKit didn't survive (the app quit while setting it
        /// up), so sync was switched off rather than crash again.
        case stoppedAfterCrash
        /// CloudKit refused the configuration (e.g. missing entitlement); local store used.
        case couldNotStart(String)
    }

    struct Setup {
        let container: ModelContainer
        let mode: Mode
        let problem: SyncProblem?
        /// Set when even the local store failed and data lives in memory only.
        let storeError: String?
    }

    /// 1.0's location (SwiftData's default), kept so existing data is found and migrated.
    static var defaultURL: URL {
        URL.applicationSupportDirectory.appendingPathComponent("default.store")
    }

    /// The CloudKit container this build was configured with, from Info.plist.
    static var configuredCloudKitContainerID: String? {
        let id = (Bundle.main.object(forInfoDictionaryKey: "HoraCloudKitContainer") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id, !id.isEmpty, !id.hasPrefix("$(") else { return nil }
        return id
    }

    typealias Opener = (Schema, ModelConfiguration) throws -> ModelContainer

    static let defaultOpener: Opener = { schema, configuration in
        try ModelContainer(for: schema, migrationPlan: HoraMigrationPlan.self, configurations: configuration)
    }

    static func open(
        syncRequested: Bool,
        cloudKitContainerID: String? = configuredCloudKitContainerID,
        url: URL = defaultURL,
        isEntitled: ((String) -> Bool)? = nil,
        hasAccount: (() -> Bool)? = nil,
        opener: Opener = defaultOpener
    ) -> Setup {
        let isEntitled = isEntitled ?? { Entitlements.allowsCloudKit(containerID: $0) }
        let hasAccount = hasAccount ?? { FileManager.default.ubiquityIdentityToken != nil }
        let schema = HoraSchema.current
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        var problem: SyncProblem?
        if syncRequested {
            // Every check happens before CloudKit is touched: when it's misconfigured it
            // traps asynchronously (after the container init returned), so a catch alone
            // can't protect the app.
            if let id = cloudKitContainerID, !isEntitled(id) {
                problem = .notEntitled
            } else if cloudKitContainerID != nil, !hasAccount() {
                problem = .noAccount
            } else if let id = cloudKitContainerID {
                do {
                    let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .private(id))
                    let container = try opener(schema, config)
                    return Setup(container: container, mode: .cloudKit(containerID: id), problem: nil, storeError: nil)
                } catch {
                    problem = .couldNotStart(error.localizedDescription)
                }
            } else {
                problem = .notConfigured
            }
        }

        do {
            // `.none` matters: the default (.automatic) would turn on CloudKit by itself
            // whenever the app has an iCloud entitlement, ignoring the user's setting.
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            return Setup(container: try opener(schema, config), mode: .local, problem: problem, storeError: nil)
        } catch {
            return Setup(container: inMemory(), mode: .inMemory, problem: problem, storeError: error.localizedDescription)
        }
    }

    // MARK: Crash-loop guard

    static let cloudOpenMarkerKey = "cloudOpenInProgress"

    /// Call before opening with CloudKit. Returns false if the previous attempt never
    /// reported healthy (the app died during CloudKit setup): don't try again.
    static func beginCloudAttempt(_ defaults: UserDefaults = .standard) -> Bool {
        if defaults.bool(forKey: cloudOpenMarkerKey) { return false }
        defaults.set(true, forKey: cloudOpenMarkerKey)
        defaults.synchronize() // must be on disk before a possible trap
        return true
    }

    /// Call once CloudKit setup has proved healthy (first mirroring event, or a while alive).
    static func cloudAttemptSucceeded(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: cloudOpenMarkerKey)
    }

    /// An empty in-memory container with the current schema and no CloudKit.
    static func inMemory() -> ModelContainer {
        let schema = HoraSchema.current
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        // An in-memory store with a valid schema doesn't fail; if it ever did there is
        // nothing sensible left to fall back to.
        return try! ModelContainer(for: schema, configurations: config)
    }
}
