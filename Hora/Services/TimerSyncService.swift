import Foundation
import Observation
import SwiftData
import UIKit

/// Which device this is, for timer sync.
nonisolated struct SyncIdentity: Equatable, Sendable {
    var id: String
    /// "iPhone", "iPad" or "Mac": what other devices call this one.
    var kind: String

    static let defaultsKey = "syncDeviceID"

    /// The vendor identifier (different on every device, also after restoring a backup onto
    /// a new one); a stored random id if the system has none yet.
    @MainActor
    static func current(defaults: UserDefaults = .standard) -> SyncIdentity {
        let id: String
        if let vendor = UIDevice.current.identifierForVendor?.uuidString {
            id = vendor
        } else if let stored = defaults.string(forKey: defaultsKey) {
            id = stored
        } else {
            id = UUID().uuidString
            defaults.set(id, forKey: defaultsKey)
        }
        let kind = ProcessInfo.processInfo.isiOSAppOnMac ? "Mac" : (UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
        return SyncIdentity(id: id, kind: kind)
    }
}

/// Handoff of the running timer to a nearby device (listed in `NSUserActivityTypes`).
nonisolated enum TimerHandoff {
    static let activityType = "eu.aquark.hora.timer"
}

/// Passes the session on only while this device holds the timer, so the Live Activity, the
/// alarm and the end notification exist on one device at a time.
final class HeldOnlyObserver: SessionObserver {
    private let inner: any SessionObserver
    private let isHolding: () -> Bool

    init(_ inner: any SessionObserver, isHolding: @escaping () -> Bool) {
        self.inner = inner
        self.isHolding = isHolding
    }

    func sessionDidChange(_ state: SessionState?, now: Date) {
        inner.sessionDidChange(isHolding() ? state : nil, now: now)
    }
}

/// Keeps the running timer (and the few synced settings) in step between devices.
///
/// It writes this device's view to its own `DeviceRow`, reads the other devices' rows when
/// iCloud delivers changes, and applies what `TimerMerge` decides. It has no network code:
/// the rows travel with the rest of the store through SwiftData's CloudKit mirroring. Off
/// (and inert) when iCloud sync is off.
@Observable
final class TimerSyncService: SessionObserver {
    static let timerKind = "timer"
    static let settingsKind = "settings"

    private(set) var view: DeviceTimerState
    @ObservationIgnored private(set) var settings: SyncedSettings
    @ObservationIgnored let isOn: Bool
    @ObservationIgnored let identity: SyncIdentity

    /// Saves a session that lost to a later one (already finished) to the log.
    @ObservationIgnored var archive: ((SessionState) -> Void)?
    @ObservationIgnored var isArchived: ((UUID) -> Bool)?
    /// The running timer was ended from another device.
    @ObservationIgnored var onNotices: (([TimerEndNotice]) -> Void)?
    /// Another device changed a synced setting.
    @ObservationIgnored var onSettings: ((SyncedSettings) -> Void)?

    @ObservationIgnored private let controller: SessionController
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private var isApplying = false

    init(controller: SessionController, context: ModelContext, identity: SyncIdentity, isOn: Bool) {
        self.controller = controller
        self.context = context
        self.identity = identity
        self.isOn = isOn
        view = DeviceTimerState(device: identity.id, deviceKind: identity.kind)
        settings = SyncedSettings()
        guard isOn else { return }
        if let data = ownRow(Self.timerKind)?.payload,
           let stored = try? JSONDecoder.hora.decode(DeviceTimerState.self, from: data), stored.device == identity.id {
            view = stored
            view.deviceKind = identity.kind
        }
        if let data = ownRow(Self.settingsKind)?.payload, let stored = try? JSONDecoder.hora.decode(SyncedSettings.self, from: data) {
            settings = stored
        }
    }

    /// Whether this device shows the Live Activity and rings the alarm.
    var isHolding: Bool { !isOn || view.isHolding }

    /// "your iPad" while another device holds the running timer; nil otherwise.
    var heldElsewhere: String? {
        guard isOn, let snap = view.current, snap.holder != identity.id else { return nil }
        return TimerMerge.place(kind: snap.holderKind, ownKind: identity.kind)
    }

    // MARK: Local changes

    func sessionDidChange(_ state: SessionState?, now: Date) {
        guard isOn, !isApplying else { return }
        var next = view
        next.recordLocal(state, now: now)
        guard next != view else { return }
        view = next
        write(Self.timerKind, view, now: now)
    }

    /// Brings the Live Activity and the alarm to this device.
    func continueHere() {
        guard isOn else { return }
        var next = view
        guard next.claimHold() else { return }
        view = next
        write(Self.timerKind, view, now: controller.timeSource.now())
        controller.broadcast()
    }

    func quickStartsChanged(_ list: QuickStartList) {
        guard isOn, !isApplying else { return }
        settings.quickStarts = Stamped(value: list, at: controller.timeSource.now(), by: identity.id)
        write(Self.settingsKind, settings, now: controller.timeSource.now())
    }

    func dailyTargetChanged(_ minutes: Int) {
        guard isOn, !isApplying else { return }
        settings.dailyTarget = Stamped(value: minutes, at: controller.timeSource.now(), by: identity.id)
        write(Self.settingsKind, settings, now: controller.timeSource.now())
    }

    // MARK: Remote changes

    /// Reads the other devices' rows and applies the merge. Cheap (a handful of small rows);
    /// call when iCloud has imported changes and when the app becomes active.
    func pull() {
        guard isOn else { return }
        let now = controller.timeSource.now()
        // Anything changed locally without this service seeing it (a fallback intent).
        sessionDidChange(controller.state, now: now)

        let remotes: [DeviceTimerState] = others(Self.timerKind).compactMap { row in
            guard var state = try? JSONDecoder.hora.decode(DeviceTimerState.self, from: row.payload) else { return nil }
            if now.timeIntervalSince(row.updatedAt) > TimerMerge.staleRowAge { state.current = nil }
            return state
        }
        let result = TimerMerge.merge(local: view, remotes: remotes, isArchived: { [isArchived] in isArchived?($0) ?? false }, now: now)
        for session in result.toArchive { archive?(session) }
        if result.state != view {
            let holdChanged = result.state.isHolding != view.isHolding
            view = result.state
            let session = view.current?.session
            let local = controller.state.flatMap { $0.isFinished ? nil : $0 }
            if session != local {
                isApplying = true
                controller.adopt(session)
                isApplying = false
            } else if holdChanged {
                controller.broadcast()
            }
            write(Self.timerKind, view, now: now)
        }
        if !result.notices.isEmpty { onNotices?(result.notices) }

        let remoteSettings = others(Self.settingsKind).compactMap { try? JSONDecoder.hora.decode(SyncedSettings.self, from: $0.payload) }
        let merged = SyncedSettings.merge([settings] + remoteSettings)
        if merged != settings {
            settings = merged
            isApplying = true
            onSettings?(merged)
            isApplying = false
            write(Self.settingsKind, settings, now: now)
        }
    }

    /// "Delete all data": removes every device's rows (they are deleted from iCloud too),
    /// then publishes this device's view again so the timer it just dropped stays dropped.
    func eraseRows() {
        guard isOn else { return }
        for row in (try? context.fetch(FetchDescriptor<DeviceRow>())) ?? [] { context.delete(row) }
        try? context.save()
        write(Self.timerKind, view, now: controller.timeSource.now())
    }

    // MARK: Rows

    private func rows(_ kind: String) -> [DeviceRow] {
        (try? context.fetch(FetchDescriptor<DeviceRow>(predicate: #Predicate { $0.kind == kind }))) ?? []
    }

    private func ownRow(_ kind: String) -> DeviceRow? {
        let id = identity.id
        return rows(kind).filter { $0.deviceID == id }.max { $0.updatedAt < $1.updatedAt }
    }

    /// The newest row of every other device.
    private func others(_ kind: String) -> [DeviceRow] {
        var newest: [String: DeviceRow] = [:]
        for row in rows(kind) where row.deviceID != identity.id {
            if let have = newest[row.deviceID], have.updatedAt >= row.updatedAt { continue }
            newest[row.deviceID] = row
        }
        return newest.values.sorted { $0.deviceID < $1.deviceID }
    }

    private func write<T: Encodable>(_ kind: String, _ value: T, now: Date) {
        guard let payload = try? JSONEncoder.hora.encode(value) else { return }
        let id = identity.id
        let mine = rows(kind).filter { $0.deviceID == id }.sorted { $0.updatedAt > $1.updatedAt }
        // One row per device: extra copies (left by a restored store) go.
        for extra in mine.dropFirst() { context.delete(extra) }
        if let row = mine.first {
            guard row.payload != payload || mine.count > 1 else { return }
            row.payload = payload
            row.updatedAt = now
        } else {
            context.insert(DeviceRow(kind: kind, deviceID: id, payload: payload, updatedAt: now))
        }
        try? context.save()
    }
}
