import CloudKit
import CoreData
import Foundation
import Observation

/// What Settings shows about iCloud sync. Only does anything when the store was opened with
/// CloudKit; it listens for the mirroring events Core Data posts (no network code here) and
/// for the iCloud account status.
@Observable
final class SyncMonitor {
    enum Account: Equatable {
        case unknown, available, noAccount, restricted, temporarilyUnavailable
    }

    private(set) var account: Account = .unknown
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    private(set) var isSyncing = false

    /// Called (debounced) after changes were imported from iCloud.
    @ObservationIgnored var onImport: (() -> Void)?
    /// Called once, when mirroring has proved it survived setup.
    @ObservationIgnored var onHealthy: (() -> Void)? {
        didSet { scheduleHealthCheck() }
    }
    @ObservationIgnored private var reportedHealthy = false

    @ObservationIgnored private var tokens: [any NSObjectProtocol] = []
    @ObservationIgnored private var importDebounce: Task<Void, Never>?
    @ObservationIgnored private let containerID: String?

    init(containerID: String?) {
        self.containerID = containerID
        guard containerID != nil else { return }
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event else { return }
            let ended = event.endDate
            let succeeded = event.succeeded
            let message = event.error?.localizedDescription
            let isImport = event.type == .import
            MainActor.assumeIsolated { self?.handle(ended: ended, succeeded: succeeded, error: message, isImport: isImport) }
        })
        tokens.append(center.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAccount() }
        })
        refreshAccount()
    }

    func refreshAccount() {
        guard let containerID else { return }
        Task {
            let status = try? await CKContainer(identifier: containerID).accountStatus()
            switch status {
            case .available: account = .available
            case .noAccount: account = .noAccount
            case .restricted: account = .restricted
            case .temporarilyUnavailable: account = .temporarilyUnavailable
            default: account = .unknown
            }
        }
    }

    private func scheduleHealthCheck() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            self?.markHealthy()
        }
    }

    private func markHealthy() {
        guard !reportedHealthy else { return }
        reportedHealthy = true
        onHealthy?()
    }

    private func handle(ended: Date?, succeeded: Bool, error: String?, isImport: Bool) {
        markHealthy()
        guard let ended else {
            isSyncing = true
            return
        }
        isSyncing = false
        if succeeded {
            lastSync = ended
            lastError = nil
            if isImport { scheduleImportHandling() }
        } else {
            lastError = error
        }
    }

    private func scheduleImportHandling() {
        importDebounce?.cancel()
        importDebounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.onImport?()
        }
    }
}
