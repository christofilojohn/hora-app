import Foundation
import SwiftData

// The store's schema history. `HoraSchemaV1` is the 1.0 schema exactly as it shipped (it
// must keep matching stores written by 1.0, so never edit it). `HoraSchemaV2` and
// `HoraSchemaV3` are frozen too (shipped shapes). `HoraSchemaV4` (1.1) is current; the app
// uses it through the typealiases in Models.swift. Frozen schemas never call into code
// written for the current types: their initialisers and the migration code that runs on
// them use their own nested types only.

// MARK: - V1 (shipped in 1.0, frozen)

enum HoraSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [TimerPreset.self, FocusSessionRecord.self, Place.self] }

    @Model
    final class TimerPreset {
        var id: UUID = UUID()
        var label: String = ""
        var minutes: Int = 25
        var hueIndex: Int = 0
        var symbol: String = "timer"
        var createdAt: Date = Date()
        var lastUsedAt: Date?

        init(label: String, minutes: Int, hueIndex: Int, symbol: String) {
            self.label = label
            self.minutes = minutes
            self.hueIndex = hueIndex
            self.symbol = symbol
            self.createdAt = Date()
        }
    }

    @Model
    final class FocusSessionRecord {
        @Attribute(.unique) var id: UUID = UUID()
        var label: String = ""
        var plannedSeconds: Double?
        var startedAt: Date = Date()
        var finishedAt: Date = Date()
        var focusedSeconds: Double = 0
        var pausedSeconds: Double = 0
        var overtimeSeconds: Double = 0
        var hueIndex: Int = 0
        var symbol: String = "timer"
        var placeID: UUID?
        var savedToCalendar: Bool = false
        var calendarEventIdentifier: String?
        var stateData: Data = Data()

        init(state: SessionState) {
            let end = state.finishedAt ?? state.lastEventDate
            id = state.id
            label = state.displayLabel
            plannedSeconds = state.plannedDuration
            startedAt = state.startedAt
            finishedAt = end
            focusedSeconds = state.focused(at: end)
            pausedSeconds = state.paused(at: end)
            overtimeSeconds = state.overtime(at: end)
            hueIndex = state.hueIndex
            symbol = state.symbol
            placeID = state.placeID
            stateData = (try? JSONEncoder.hora.encode(state)) ?? Data()
        }
    }

    @Model
    final class Place {
        @Attribute(.unique) var id: UUID = UUID()
        var name: String = ""
        var latitude: Double = 0
        var longitude: Double = 0
        var visitCount: Int = 1
        var createdAt: Date = Date()

        init(latitude: Double, longitude: Double, name: String = "") {
            self.latitude = latitude
            self.longitude = longitude
            self.name = name
        }
    }
}

// MARK: - V2 (frozen)

/// CloudKit-compatible: every stored property is optional or has a default, nothing is
/// `.unique` (CloudKit can't enforce uniqueness; duplicates are merged by `StoreMaintenance`
/// instead), and there are no relationships. Indexed on what queries sort and filter by.
enum HoraSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] { [TimerPreset.self, FocusSessionRecord.self, Place.self, Category.self] }

    /// What a colour means ("Work", "Free time"). Sessions, cards and quick starts point at
    /// one by id; finished sessions also keep a copy of its name and hue, so history stays
    /// readable (and fast to list) after a category is edited or deleted.
    @Model
    nonisolated final class Category {
        #Index<Category>([\.id], [\.sortOrder])

        /// Deterministic for the starter categories, so seeding on two devices converges.
        var id: UUID = UUID()
        var instanceID: UUID = UUID()
        var name: String = ""
        var hueIndex: Int = 0
        var symbol: String = "circle.fill"
        var sortOrder: Int = 0
        var isArchived: Bool = false
        /// Whether calendar auto-save logs sessions in this category.
        var autoSavesToCalendar: Bool = true
        var createdAt: Date = Date()

        init(id: UUID = UUID(), name: String, hueIndex: Int, symbol: String, sortOrder: Int, createdAt: Date = Date()) {
            self.id = id
            self.instanceID = UUID()
            self.name = name
            self.hueIndex = hueIndex
            self.symbol = symbol
            self.sortOrder = sortOrder
            self.createdAt = createdAt
        }
    }

    /// A saved timer card on the home screen.
    @Model
    nonisolated final class TimerPreset {
        #Index<TimerPreset>([\.id], [\.createdAt])

        /// Logical identity. Deterministic for the built-in cards, so two devices that both
        /// seeded them converge on one copy after sync.
        var id: UUID = UUID()
        /// Random per stored row; a stable tie-breaker when merging duplicates.
        var instanceID: UUID = UUID()
        var label: String = ""
        /// 0 = open-ended (count-up).
        var minutes: Int = 25
        var hueIndex: Int = 0
        var symbol: String = "timer"
        var createdAt: Date = Date()
        var lastUsedAt: Date?
        var categoryID: UUID?

        init(id: UUID = UUID(), label: String, minutes: Int, hueIndex: Int, symbol: String, createdAt: Date = Date()) {
            self.id = id
            self.instanceID = UUID()
            self.label = label
            self.minutes = minutes
            self.hueIndex = hueIndex
            self.symbol = symbol
            self.createdAt = createdAt
        }

        var plannedMinutes: Double? { minutes > 0 ? Double(minutes) : nil }
    }

    /// A finished session (focus or break).
    ///
    /// Everything a list, chart, insight or the learner needs is stored as a scalar at save
    /// time, so no read path ever decodes the timeline. The full timeline (runs, pauses,
    /// subtasks, parking-lot notes) is kept as one compact JSON payload in `stateData`: it is
    /// only read when one session is opened or exported, never queried, and one payload per
    /// session is one CloudKit record instead of a record per pause/subtask/note.
    @Model
    nonisolated final class FocusSessionRecord {
        #Index<FocusSessionRecord>([\.id], [\.startedAt], [\.finishedAt], [\.labelKey], [\.placeID], [\.categoryID], [\.isBreak, \.startedAt])

        var id: UUID = UUID()
        var instanceID: UUID = UUID()
        var label: String = ""
        /// `LabelNormalizer.normalize(label)`: groups "Emails"/"email" for recents and learning.
        var labelKey: String = ""
        var plannedSeconds: Double?
        var startedAt: Date = Date()
        var finishedAt: Date = Date()
        var focusedSeconds: Double = 0
        var pausedSeconds: Double = 0
        /// Start to finish, wall clock.
        var wallSeconds: Double = 0
        var overtimeSeconds: Double = 0
        /// Local hour (0...23) and weekday (1...7, Sunday = 1) the session started, fixed at save.
        var startHour: Int = 0
        var weekday: Int = 1
        var pauseCount: Int = 0
        var pausesBreak: Int = 0
        var pausesDistracted: Int = 0
        var pausesInterrupted: Int = 0
        var pausesOther: Int = 0
        var pausesUnlabelled: Int = 0
        var subtaskCount: Int = 1
        var noteCount: Int = 0
        /// Break timers are logged, but never count as focus or feed the learner.
        var isBreak: Bool = false
        var hueIndex: Int = 0
        var symbol: String = "timer"
        var placeID: UUID?
        var categoryID: UUID?
        /// Copied from the category when saved (or when changed later).
        var categoryName: String = ""
        var categoryHue: Int?
        var savedToCalendar: Bool = false
        var calendarEventIdentifier: String?
        var stateData: Data = Data()

        /// Writes a V2 row exactly as V2 did (used to build V2 stores in migration tests).
        init(state: SessionState, calendar: Calendar = .current) {
            let end = state.finishedAt ?? state.lastEventDate
            id = state.id
            instanceID = UUID()
            hueIndex = state.hueIndex
            symbol = state.symbol
            label = state.displayLabel
            labelKey = LabelNormalizer.normalize(label)
            plannedSeconds = state.plannedDuration
            startedAt = state.startedAt
            finishedAt = end
            focusedSeconds = state.focused(at: end)
            pausedSeconds = state.paused(at: end)
            wallSeconds = state.wallElapsed(at: end)
            overtimeSeconds = state.overtime(at: end)
            startHour = calendar.component(.hour, from: state.startedAt)
            weekday = calendar.component(.weekday, from: state.startedAt)
            pauseCount = state.pauses.count
            var tally = PauseTally()
            for p in state.pauses { tally.add(p.reason) }
            pausesBreak = tally.takingBreak
            pausesDistracted = tally.distracted
            pausesInterrupted = tally.interrupted
            pausesOther = tally.other
            pausesUnlabelled = tally.none
            subtaskCount = state.subtasks.count
            noteCount = state.notes.count
            isBreak = state.isBreakSession
            placeID = state.placeID
            categoryID = state.categoryID
            stateData = (try? JSONEncoder.hora.encode(state)) ?? Data()
        }
    }

    /// A learned place (cluster of coarse location fixes). Only exists if the user opted in.
    @Model
    nonisolated final class Place {
        #Index<Place>([\.id])

        var id: UUID = UUID()
        var instanceID: UUID = UUID()
        var name: String = ""
        var latitude: Double = 0
        var longitude: Double = 0
        var visitCount: Int = 1
        var createdAt: Date = Date()

        init(id: UUID = UUID(), latitude: Double, longitude: Double, name: String = "") {
            self.id = id
            self.instanceID = UUID()
            self.latitude = latitude
            self.longitude = longitude
            self.name = name
        }

        var displayName: String { name.isEmpty ? "Unnamed place" : name }
        var point: PlacePoint { PlacePoint(id: id, latitude: latitude, longitude: longitude, visits: visitCount) }
    }
}

// MARK: - V3 (frozen)

/// V2 plus privacy and "hidden from Recents". Purely additive (every new column defaulted),
/// so V2 → V3 is lightweight; still CloudKit-compatible. Frozen.
enum HoraSchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }
    static var models: [any PersistentModel.Type] { [TimerPreset.self, FocusSessionRecord.self, Place.self, Category.self] }

    @Model
    nonisolated final class Category {
        #Index<Category>([\.id], [\.sortOrder])

        var id: UUID = UUID()
        var instanceID: UUID = UUID()
        var name: String = ""
        var hueIndex: Int = 0
        var symbol: String = "circle.fill"
        var sortOrder: Int = 0
        var isArchived: Bool = false
        var autoSavesToCalendar: Bool = true
        var createdAt: Date = Date()

        init(id: UUID = UUID(), name: String, hueIndex: Int, symbol: String, sortOrder: Int, createdAt: Date = Date()) {
            self.id = id
            self.instanceID = UUID()
            self.name = name
            self.hueIndex = hueIndex
            self.symbol = symbol
            self.sortOrder = sortOrder
            self.createdAt = createdAt
        }
    }

    @Model
    nonisolated final class TimerPreset {
        #Index<TimerPreset>([\.id], [\.createdAt])

        var id: UUID = UUID()
        var instanceID: UUID = UUID()
        var label: String = ""
        /// 0 = open-ended (count-up).
        var minutes: Int = 25
        var hueIndex: Int = 0
        var symbol: String = "timer"
        var createdAt: Date = Date()
        var lastUsedAt: Date?
        var categoryID: UUID?
        /// New in V3: sessions started from this card are private (name kept off the Lock
        /// Screen, widgets, notifications, Siri and the calendar).
        var isPrivate: Bool = false

        init(id: UUID = UUID(), label: String, minutes: Int, hueIndex: Int, symbol: String, createdAt: Date = Date()) {
            self.id = id
            self.instanceID = UUID()
            self.label = label
            self.minutes = minutes
            self.hueIndex = hueIndex
            self.symbol = symbol
            self.createdAt = createdAt
        }

        var plannedMinutes: Double? { minutes > 0 ? Double(minutes) : nil }
    }

    /// A finished session (focus or break). See V2 for the storage design; V3 adds
    /// `isPrivate` and `hiddenFromRecents`.
    @Model
    nonisolated final class FocusSessionRecord {
        #Index<FocusSessionRecord>([\.id], [\.startedAt], [\.finishedAt], [\.labelKey], [\.placeID], [\.categoryID], [\.isBreak, \.startedAt],
                                   [\.isBreak, \.hiddenFromRecents, \.finishedAt])

        var id: UUID = UUID()
        var instanceID: UUID = UUID()
        var label: String = ""
        var labelKey: String = ""
        var plannedSeconds: Double?
        var startedAt: Date = Date()
        var finishedAt: Date = Date()
        var focusedSeconds: Double = 0
        var pausedSeconds: Double = 0
        var wallSeconds: Double = 0
        var overtimeSeconds: Double = 0
        var startHour: Int = 0
        var weekday: Int = 1
        var pauseCount: Int = 0
        var pausesBreak: Int = 0
        var pausesDistracted: Int = 0
        var pausesInterrupted: Int = 0
        var pausesOther: Int = 0
        var pausesUnlabelled: Int = 0
        var subtaskCount: Int = 1
        var noteCount: Int = 0
        var isBreak: Bool = false
        var hueIndex: Int = 0
        var symbol: String = "timer"
        var placeID: UUID?
        var categoryID: UUID?
        var categoryName: String = ""
        var categoryHue: Int?
        var savedToCalendar: Bool = false
        var calendarEventIdentifier: String?
        var stateData: Data = Data()
        /// New in V3: the name stays in the app only (mirrors `SessionState.isPrivate`).
        var isPrivate: Bool = false
        /// New in V3: "Remove from Recents" — still in the log, Insights and learning.
        var hiddenFromRecents: Bool = false

        /// Writes a V3 row exactly as V3 did (used to build V3 stores in migration tests).
        init(state: SessionState, calendar: Calendar = .current) {
            let end = state.finishedAt ?? state.lastEventDate
            id = state.id
            instanceID = UUID()
            hueIndex = state.hueIndex
            symbol = state.symbol
            label = state.displayLabel
            labelKey = LabelNormalizer.normalize(label)
            plannedSeconds = state.plannedDuration
            startedAt = state.startedAt
            finishedAt = end
            focusedSeconds = state.focused(at: end)
            pausedSeconds = state.paused(at: end)
            wallSeconds = state.wallElapsed(at: end)
            overtimeSeconds = state.overtime(at: end)
            startHour = calendar.component(.hour, from: state.startedAt)
            weekday = calendar.component(.weekday, from: state.startedAt)
            pauseCount = state.pauses.count
            var tally = PauseTally()
            for p in state.pauses { tally.add(p.reason) }
            pausesBreak = tally.takingBreak
            pausesDistracted = tally.distracted
            pausesInterrupted = tally.interrupted
            pausesOther = tally.other
            pausesUnlabelled = tally.none
            subtaskCount = state.subtasks.count
            noteCount = state.notes.count
            isBreak = state.isBreakSession
            placeID = state.placeID
            categoryID = state.categoryID
            isPrivate = state.isPrivateSession
            stateData = (try? JSONEncoder.hora.encode(state)) ?? Data()
        }
    }

    @Model
    nonisolated final class Place {
        #Index<Place>([\.id])

        var id: UUID = UUID()
        var instanceID: UUID = UUID()
        var name: String = ""
        var latitude: Double = 0
        var longitude: Double = 0
        var visitCount: Int = 1
        var createdAt: Date = Date()

        init(id: UUID = UUID(), latitude: Double, longitude: Double, name: String = "") {
            self.id = id
            self.instanceID = UUID()
            self.latitude = latitude
            self.longitude = longitude
            self.name = name
        }

        var displayName: String { name.isEmpty ? "Unnamed place" : name }
        var point: PlacePoint {
            PlacePoint(id: id, latitude: latitude, longitude: longitude, visits: visitCount,
                       isNamed: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

// MARK: - V4 (current)

/// V3 plus a per-card alarm choice (1.1). Purely additive (the new column is defaulted), so
/// V3 → V4 is lightweight; still CloudKit-compatible (Production gains one field,
/// `CD_alarmMode` on `CD_TimerPreset`).
enum HoraSchemaV4: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }
    static var models: [any PersistentModel.Type] { [TimerPreset.self, FocusSessionRecord.self, Place.self, Category.self] }

    @Model
    nonisolated final class Category {
        #Index<Category>([\.id], [\.sortOrder])

        var id: UUID = UUID()
        var instanceID: UUID = UUID()
        var name: String = ""
        var hueIndex: Int = 0
        var symbol: String = "circle.fill"
        var sortOrder: Int = 0
        var isArchived: Bool = false
        var autoSavesToCalendar: Bool = true
        var createdAt: Date = Date()

        init(id: UUID = UUID(), name: String, hueIndex: Int, symbol: String, sortOrder: Int, createdAt: Date = Date()) {
            self.id = id
            self.instanceID = UUID()
            self.name = name
            self.hueIndex = hueIndex
            self.symbol = symbol
            self.sortOrder = sortOrder
            self.createdAt = createdAt
        }
    }

    @Model
    nonisolated final class TimerPreset {
        #Index<TimerPreset>([\.id], [\.createdAt])

        var id: UUID = UUID()
        var instanceID: UUID = UUID()
        var label: String = ""
        /// 0 = open-ended (count-up).
        var minutes: Int = 25
        var hueIndex: Int = 0
        var symbol: String = "timer"
        var createdAt: Date = Date()
        var lastUsedAt: Date?
        var categoryID: UUID?
        /// Sessions started from this card are private (name kept off the Lock
        /// Screen, widgets, notifications, Siri and the calendar).
        var isPrivate: Bool = false
        /// New in V4: `AlarmChoice` raw value (0 Default, 1 On, 2 Off) for sessions started
        /// from this card. Read through `alarmChoice`.
        var alarmMode: Int = 0

        init(id: UUID = UUID(), label: String, minutes: Int, hueIndex: Int, symbol: String, createdAt: Date = Date()) {
            self.id = id
            self.instanceID = UUID()
            self.label = label
            self.minutes = minutes
            self.hueIndex = hueIndex
            self.symbol = symbol
            self.createdAt = createdAt
        }

        var plannedMinutes: Double? { minutes > 0 ? Double(minutes) : nil }
    }

    /// A finished session (focus or break). See V2 for the storage design; unchanged from V3.
    @Model
    nonisolated final class FocusSessionRecord {
        #Index<FocusSessionRecord>([\.id], [\.startedAt], [\.finishedAt], [\.labelKey], [\.placeID], [\.categoryID], [\.isBreak, \.startedAt],
                                   [\.isBreak, \.hiddenFromRecents, \.finishedAt])

        var id: UUID = UUID()
        var instanceID: UUID = UUID()
        var label: String = ""
        var labelKey: String = ""
        var plannedSeconds: Double?
        var startedAt: Date = Date()
        var finishedAt: Date = Date()
        var focusedSeconds: Double = 0
        var pausedSeconds: Double = 0
        var wallSeconds: Double = 0
        var overtimeSeconds: Double = 0
        var startHour: Int = 0
        var weekday: Int = 1
        var pauseCount: Int = 0
        var pausesBreak: Int = 0
        var pausesDistracted: Int = 0
        var pausesInterrupted: Int = 0
        var pausesOther: Int = 0
        var pausesUnlabelled: Int = 0
        var subtaskCount: Int = 1
        var noteCount: Int = 0
        var isBreak: Bool = false
        var hueIndex: Int = 0
        var symbol: String = "timer"
        var placeID: UUID?
        var categoryID: UUID?
        var categoryName: String = ""
        var categoryHue: Int?
        var savedToCalendar: Bool = false
        var calendarEventIdentifier: String?
        var stateData: Data = Data()
        /// The name stays in the app only (mirrors `SessionState.isPrivate`).
        var isPrivate: Bool = false
        /// "Remove from Recents" — still in the log, Insights and learning.
        var hiddenFromRecents: Bool = false

        init(state: SessionState, calendar: Calendar = .current) {
            id = state.id
            instanceID = UUID()
            hueIndex = state.hueIndex
            symbol = state.symbol
            apply(state, calendar: calendar)
        }
    }

    @Model
    nonisolated final class Place {
        #Index<Place>([\.id])

        var id: UUID = UUID()
        var instanceID: UUID = UUID()
        var name: String = ""
        var latitude: Double = 0
        var longitude: Double = 0
        var visitCount: Int = 1
        var createdAt: Date = Date()

        init(id: UUID = UUID(), latitude: Double, longitude: Double, name: String = "") {
            self.id = id
            self.instanceID = UUID()
            self.latitude = latitude
            self.longitude = longitude
            self.name = name
        }

        var displayName: String { name.isEmpty ? "Unnamed place" : name }
        var point: PlacePoint {
            PlacePoint(id: id, latitude: latitude, longitude: longitude, visits: visitCount,
                       isNamed: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

// MARK: - V5 (1.2): one new table, the rest unchanged

/// 1.2 adds `DeviceRow`: what each device publishes about the running timer and the few
/// settings that sync. The other four models are V4's own classes, unchanged.
enum HoraSchemaV5: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [HoraSchemaV4.TimerPreset.self, HoraSchemaV4.FocusSessionRecord.self, HoraSchemaV4.Place.self, HoraSchemaV4.Category.self, DeviceRow.self]
    }

    /// One row per device and kind, written only by that device, so two devices never
    /// change the same record and CloudKit has nothing to resolve. The payload is JSON
    /// (`DeviceTimerState` or `SyncedSettings`); merging happens in `TimerMerge`.
    @Model
    nonisolated final class DeviceRow {
        #Index<DeviceRow>([\.kind, \.deviceID])

        var kind: String = ""
        var deviceID: String = ""
        var instanceID: UUID = UUID()
        var updatedAt: Date = Date()
        var payload: Data = Data()

        init(kind: String, deviceID: String, payload: Data, updatedAt: Date) {
            self.kind = kind
            self.deviceID = deviceID
            self.instanceID = UUID()
            self.payload = payload
            self.updatedAt = updatedAt
        }
    }
}

// MARK: - Migration

enum HoraMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [HoraSchemaV1.self, HoraSchemaV2.self, HoraSchemaV3.self, HoraSchemaV4.self, HoraSchemaV5.self] }

    /// V1 → V2: new columns get their defaults through the lightweight part (the unique
    /// constraints are dropped there too); afterwards every record gets its derived fields
    /// from its stored timeline, every row a fresh `instanceID`, and duplicates are merged.
    static var stages: [MigrationStage] {
        [
            .custom(fromVersion: HoraSchemaV1.self, toVersion: HoraSchemaV2.self, willMigrate: nil) { context in
                try StoreMaintenance.backfillAfterV1Migration(context)
            },
            // V2 → V3: new columns only (all defaulted). In 1.0 this stage also merged
            // duplicates with the then-current types; that now happens after the last stage
            // (V3's types are no longer current, so running current-type code here would
            // read a V3 store through V4 classes).
            .lightweight(fromVersion: HoraSchemaV2.self, toVersion: HoraSchemaV3.self),
            // V3 → V4 (1.1): one new defaulted column on cards. Afterwards merge duplicates
            // with the current types (needed for stores coming from V1/V2; a V3 store's
            // pass finds nothing and writes nothing).
            .custom(fromVersion: HoraSchemaV3.self, toVersion: HoraSchemaV4.self, willMigrate: nil) { context in
                _ = try StoreMaintenance.dedupe(context)
            },
            // V4 → V5 (1.2): one new, empty table.
            .lightweight(fromVersion: HoraSchemaV4.self, toVersion: HoraSchemaV5.self),
        ]
    }
}
