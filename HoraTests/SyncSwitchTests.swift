import Foundation
import SwiftData
import Testing
@testable import Hora

/// Turning iCloud sync on reopens the store while the app runs (no restart).
@Suite("Turning sync on without a restart")
@MainActor
struct SyncSwitchTests {
    private func container(at url: URL) throws -> ModelContainer {
        let schema = HoraSchema.current
        return try HoraStore.defaultOpener(schema, ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
    }

    private let quietMonitor: (HoraStore.Mode, UserDefaults) -> SyncMonitor = { _, _ in SyncMonitor(containerID: nil) }

    @Test func reopensTheSameStoreAndStartsTimerSync() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("hora.store")
        let clock = ManualTimeSource()
        let model = TestSupport.model(clock: clock, container: try container(at: url))
        #expect(!model.timerSync.isOn)

        // History made before sync was on.
        model.startSession(label: "Before", minutes: 25, hueIndex: 0, symbol: "timer")
        clock.advance(600)
        model.finishActiveSession(present: false)
        let before = try model.context.fetch(FetchDescriptor<FocusSessionRecord>()).map(\.id)
        #expect(before.count == 1)
        // A timer is running while the switch happens.
        model.startSession(label: "Running", minutes: 25, hueIndex: 0, symbol: "timer")
        let running = try #require(model.controller.state?.id)

        model.iCloudSyncEnabled = true
        let reopened = try container(at: url)
        model.turnOnSyncNow(open: {
            HoraStore.Setup(container: reopened, mode: .cloudKit(containerID: "test"), problem: nil, storeError: nil)
        }, monitor: quietMonitor)

        #expect(model.container === reopened)
        #expect(model.storeInfo.mode == .cloudKit(containerID: "test"))
        #expect(model.storeInfo.syncRequestedAtLaunch)
        #expect(model.storeGeneration == 1)
        #expect(model.timerSync.isOn)
        // Nothing lost, nothing duplicated, and the timer carried on.
        #expect(try model.context.fetch(FetchDescriptor<FocusSessionRecord>()).map(\.id) == before)
        #expect(model.controller.state?.id == running)
        // The running timer is published for other devices straight away.
        #expect(model.timerSync.view.current?.session.id == running)
        #expect(try model.context.fetch(FetchDescriptor<DeviceRow>()).contains { $0.kind == TimerSyncService.timerKind })

        // Later changes go through the new timer sync, once.
        clock.advance(60)
        model.controller.pause()
        #expect(model.timerSync.view.current?.session.isPaused == true)
        model.finishActiveSession(present: false)
        #expect(try model.context.fetch(FetchDescriptor<FocusSessionRecord>()).count == 2)

        // A second call does nothing.
        model.turnOnSyncNow(open: { Issue.record("opened twice"); return HoraStore.Setup(container: reopened, mode: .local, problem: nil, storeError: nil) }, monitor: quietMonitor)
        #expect(model.storeGeneration == 1)
    }

    @Test func staysLocalAndSaysWhyWhenICloudCannotStart() throws {
        let model = TestSupport.model()
        let original = model.container
        model.iCloudSyncEnabled = true
        model.turnOnSyncNow(open: {
            HoraStore.Setup(container: HoraStore.inMemory(), mode: .local, problem: .noAccount, storeError: nil)
        }, monitor: quietMonitor)

        #expect(model.container === original)
        #expect(model.storeGeneration == 0)
        #expect(!model.timerSync.isOn)
        #expect(model.storeInfo.problem == .noAccount)
        let status = SyncStatus.make(requested: true, store: model.storeInfo, account: .unknown, lastSync: nil, lastError: nil)
        guard case .unavailable = status else { Issue.record("expected unavailable, got \(status)"); return }
    }

    @Test func doesNothingWhileTheSettingIsOff() {
        let model = TestSupport.model()
        model.turnOnSyncNow(open: { Issue.record("opened"); return HoraStore.Setup(container: HoraStore.inMemory(), mode: .local, problem: nil, storeError: nil) })
        #expect(model.storeGeneration == 0)
    }
}
