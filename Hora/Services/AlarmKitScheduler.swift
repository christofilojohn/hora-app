import AlarmKit
import AppIntents
import Foundation
import SwiftUI

/// Hora's alarms carry no metadata: the alert shows only its title (public copy).
nonisolated struct HoraAlarmMetadata: AlarmMetadata {}

/// `AlarmScheduling` on AlarmKit. Each alarm is a one-off alert at a fixed date, with no
/// countdown presentation: Hora's own Live Activity already shows the countdown, and an
/// AlarmKit countdown would add a second one.
///
/// Buttons: the system's Stop silences it and the session runs on into overtime (the
/// alarm never ends a session); the secondary "Finish" runs `FinishIntent`, the same
/// intent as the Live Activity's Finish button.
final class AlarmKitScheduler: AlarmScheduling {
    private var manager: AlarmManager? { Self.isAvailable ? AlarmManager.shared : nil }

    /// AlarmKit is iOS-only; an iPhone/iPad app running on a Mac has none.
    static var isAvailable: Bool {
        !ProcessInfo.processInfo.isiOSAppOnMac && !ProcessInfo.processInfo.isMacCatalystApp
    }

    var access: AlarmAccess {
        guard let manager else { return .unsupported }
        return Self.map(manager.authorizationState)
    }

    func requestAccess() async -> AlarmAccess {
        guard let manager else { return .unsupported }
        do {
            return Self.map(try await Self.requestAuthorization())
        } catch {
            // Not determined after a failed request means AlarmKit can't be used here.
            let state = Self.map(manager.authorizationState)
            return state == .notDetermined ? .unsupported : state
        }
    }

    func scheduled() -> [ScheduledAlarm] {
        guard let manager, manager.authorizationState == .authorized else { return [] }
        return ((try? manager.alarms) ?? []).map { alarm in
            var date: Date?
            if case .fixed(let d) = alarm.schedule { date = d }
            return ScheduledAlarm(id: alarm.id, fireDate: date)
        }
    }

    func schedule(_ plan: AlarmPlan) async throws {
        guard manager != nil else { return }
        try await Self.schedule(plan, tint: Palette.color(plan.hueIndex), finish: FinishIntent())
    }

    // AlarmManager isn't Sendable: these talk to it from outside the main actor, building
    // everything they hand it locally.

    private nonisolated static func requestAuthorization() async throws -> AlarmManager.AuthorizationState {
        try await AlarmManager.shared.requestAuthorization()
    }

    private nonisolated static func schedule(_ plan: AlarmPlan, tint: Color, finish finishIntent: FinishIntent) async throws {
        let finish = AlarmButton(text: "Finish", textColor: .white, systemImageName: "checkmark")
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: "\(plan.title)", secondaryButton: finish, secondaryButtonBehavior: .custom)
        } else {
            let stop = AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill")
            alert = AlarmPresentation.Alert(title: "\(plan.title)", stopButton: stop, secondaryButton: finish, secondaryButtonBehavior: .custom)
        }
        let attributes = AlarmAttributes<HoraAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: HoraAlarmMetadata(),
            tintColor: tint
        )
        let configuration = AlarmManager.AlarmConfiguration<HoraAlarmMetadata>.alarm(
            schedule: .fixed(plan.fireDate),
            attributes: attributes,
            secondaryIntent: finishIntent
        )
        _ = try await AlarmManager.shared.schedule(id: plan.id, configuration: configuration)
    }

    func cancel(_ id: UUID) {
        try? manager?.cancel(id: id)
    }

    private static func map(_ state: AlarmManager.AuthorizationState) -> AlarmAccess {
        switch state {
        case .authorized: .authorized
        case .denied: .denied
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }
}
