#if DEBUG
import CoreData
import Foundation
import SwiftData
import Synchronization

/// Development builds only: asks CloudKit to create every record type and field of the
/// current model in the container's **Development** environment, so the schema can then be
/// deployed to Production in the CloudKit Console in one go.
///
/// Without this, CloudKit only learns a field the first time a real value is saved into
/// it, and anything nobody happened to use is missing from Production.
///
/// It works on a throwaway store file, never the user's own store, and writes no user data
/// to iCloud (CloudKit's schema initialiser saves and deletes placeholder records).
nonisolated enum CloudSchemaSetup {
    enum Failure: LocalizedError {
        case notConfigured, notEntitled, noAccount, noModel

        var errorDescription: String? {
            switch self {
            case .notConfigured: "This build has no iCloud container."
            case .notEntitled: "This build isn't signed for iCloud."
            case .noAccount: "Sign in to iCloud on this device first."
            case .noModel: "Couldn't build the data model."
            }
        }
    }

    private final class ErrorBox: @unchecked Sendable { var error: Error? }
    private static let keepAlive = Mutex<NSPersistentCloudKitContainer?>(nil)

    /// Slow (it talks to CloudKit); call it off the main actor.
    static func createDevelopmentSchema(containerID: String?) async throws {
        guard let containerID else { throw Failure.notConfigured }
        guard Entitlements.allowsCloudKit(containerID: containerID) else { throw Failure.notEntitled }
        guard FileManager.default.ubiquityIdentityToken != nil else { throw Failure.noAccount }
        // The current schema (keep in step with `HoraSchema.current`).
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: HoraSchemaV4.models) else { throw Failure.noModel }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-schema-setup", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let description = NSPersistentStoreDescription(url: folder.appendingPathComponent("schema.store"))
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: containerID)
        description.shouldAddStoreAsynchronously = false

        let container = NSPersistentCloudKitContainer(name: "HoraSchemaSetup", managedObjectModel: model)
        container.persistentStoreDescriptions = [description]
        let box = ErrorBox()
        container.loadPersistentStores { _, error in box.error = error }
        if let error = box.error { throw error }

        try container.initializeCloudKitSchema()

        // Keep the container and its file until the app quits: CloudKit mirroring keeps
        // working on the store in the background, and tearing it down under it crashes
        // (seen on device). The folder is cleared at the start of the next run.
        keepAlive.withLock { $0 = container }
    }
}
#endif
