import Foundation
import SwiftData
@testable import Hora

enum TestSupport {
    /// An app model on an in-memory store, its own defaults, no Live Activities, no widget file.
    static func model(clock: ManualTimeSource = ManualTimeSource(),
                      container: ModelContainer = HoraStore.inMemory(),
                      defaults: UserDefaults? = nil,
                      learning: LearningService = LearningService(vectorizer: NoVectors()),
                      location: LocationService? = nil,
                      alarmScheduler: (any AlarmScheduling)? = nil,
                      store: InMemoryActiveSessionStore = InMemoryActiveSessionStore(),
                      syncIdentity: SyncIdentity? = nil) -> AppModel {
        let controller = SessionController(timeSource: clock, store: store)
        let defaults = defaults ?? freshDefaults()
        return AppModel(container: container, controller: controller, defaults: defaults,
                        learning: learning, widgetSnapshotURL: nil,
                        location: location ?? LocationService(provider: SimulatedLocationProvider(access: .notDetermined)),
                        schedulesSuggestions: false, liveActivitiesEnabled: false,
                        alarmScheduler: alarmScheduler ?? FakeAlarmScheduler(access: .notDetermined),
                        loadHistoryInBackground: false, syncIdentity: syncIdentity, launchArguments: ["-skipIntro"])
    }

    /// Whether a configuration has CloudKit explicitly off (`.none`).
    static func isLocal(_ config: ModelConfiguration) -> Bool {
        String(describing: config.cloudKitDatabase) == String(describing: ModelConfiguration.CloudKitDatabase.none)
    }

    static func freshDefaults() -> UserDefaults {
        let name = "hora-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    static func tempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hora-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A finished session with a pause (with a reason), a split and a note.
    static func finishedState(label: String, start: Date, planned: TimeInterval? = 25 * 60,
                              focus: TimeInterval = 30 * 60, isBreak: Bool = false, place: UUID? = nil) -> SessionState {
        var s = SessionState.start(label: label, plannedDuration: planned, isBreak: isBreak, at: start)
        s.placeID = place
        s.pause(at: start.addingTimeInterval(focus / 2))
        s.setPauseReason(.distracted)
        s.resume(at: start.addingTimeInterval(focus / 2 + 120))
        s.split(at: start.addingTimeInterval(focus / 2 + 180), nextName: "Second half")
        s.addNote("A stray thought", at: start.addingTimeInterval(focus / 2 + 200))
        s.finish(at: start.addingTimeInterval(focus + 120))
        return s
    }
}

extension Calendar {
    /// Gregorian, UTC, weeks starting Sunday: deterministic for date maths in tests.
    static var testing: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 1
        return c
    }
}
