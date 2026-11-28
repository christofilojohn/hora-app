import Foundation

/// What Settings says about iCloud sync, in plain words. Pure, so every state is testable.
enum SyncStatus: Equatable {
    case off
    /// Turned on, but the store couldn't be reopened while running (rare: turning it on
    /// normally applies at once); it applies the next time Hora starts.
    case turnsOnAfterRestart
    case turnsOffAfterRestart
    case unavailable(String)
    case on(detail: String)

    var title: String {
        switch self {
        case .off: "Off"
        case .turnsOnAfterRestart: "Turns on next launch"
        case .turnsOffAfterRestart: "Turns off next launch"
        case .unavailable: "Unavailable"
        case .on: "On"
        }
    }

    var symbol: String {
        switch self {
        case .off: "icloud.slash"
        case .turnsOnAfterRestart, .turnsOffAfterRestart: "arrow.clockwise.icloud"
        case .unavailable: "exclamationmark.icloud"
        case .on: "checkmark.icloud"
        }
    }

    /// Only states that need the user to know or do something get a sentence; "on" and
    /// "off" speak for themselves.
    var showsExplanation: Bool {
        switch self {
        case .off, .on: false
        default: true
        }
    }

    var explanation: String {
        switch self {
        case .off:
            "Everything stays on \(DeviceNoun.this)."
        case .turnsOnAfterRestart:
            "Applies when Hora next opens. To apply now, swipe it away in the app switcher and reopen."
        case .turnsOffAfterRestart:
            "Applies when Hora next opens. Your data stays on \(DeviceNoun.this)."
        case .unavailable(let why):
            why
        case .on(let detail):
            detail
        }
    }

    static func make(
        requested: Bool,
        store: StoreInfo,
        account: SyncMonitor.Account,
        lastSync: Date?,
        lastError: String?,
        now: Date = .now
    ) -> SyncStatus {
        let runningWithCloud: Bool = {
            if case .cloudKit = store.mode { return true }
            return false
        }()
        if !requested {
            if store.problem == .stoppedAfterCrash {
                return .unavailable("Hora quit while starting iCloud last time, so sync was turned off and your data stayed on \(DeviceNoun.this). You can try again.")
            }
            return runningWithCloud ? .turnsOffAfterRestart : .off
        }
        if !store.syncRequestedAtLaunch {
            return .turnsOnAfterRestart
        }
        if let problem = store.problem {
            switch problem {
            case .notConfigured:
                return .unavailable("This build of Hora isn't set up for iCloud, so your data stays on \(DeviceNoun.this).")
            case .noAccount:
                return .unavailable("You're not signed in to iCloud (or iCloud Drive is off). Your data stays on \(DeviceNoun.this) until it's available.")
            case .stoppedAfterCrash:
                return .unavailable("Hora quit while starting iCloud last time, so sync was turned off and your data stayed on \(DeviceNoun.this). You can try again.")
            case .notEntitled:
                return .unavailable("This copy of Hora isn't signed for iCloud, so your data stays on \(DeviceNoun.this).")
            case .couldNotStart(let message):
                return .unavailable("iCloud couldn't start (\(message)). Your data is safe on \(DeviceNoun.this).")
            }
        }
        if store.mode == .inMemory {
            return .unavailable("Hora couldn't open its data this time, so nothing can sync. Restart Hora to try again.")
        }
        guard runningWithCloud else { return .off }
        switch account {
        case .noAccount:
            return .unavailable("You're not signed in to iCloud. Sign in from the Settings app to sync; until then everything stays on \(DeviceNoun.this).")
        case .restricted:
            return .unavailable("iCloud is restricted on this device (for example by Screen Time or a management profile). Your data stays on \(DeviceNoun.this).")
        case .temporarilyUnavailable:
            return .unavailable("iCloud is temporarily unavailable. Hora will sync when it's back; your data is safe on \(DeviceNoun.this) meanwhile.")
        case .unknown, .available:
            break
        }
        if let lastError {
            return .on(detail: "Syncing with your private iCloud. The last attempt didn't finish: \(lastError)")
        }
        if let lastSync {
            let when = lastSync.formatted(.relative(presentation: .named, unitsStyle: .wide))
            return .on(detail: "Syncing with your private iCloud. Last synced \(when).")
        }
        return .on(detail: "Syncing with your private iCloud. The first sync can take a few minutes.")
    }
}
