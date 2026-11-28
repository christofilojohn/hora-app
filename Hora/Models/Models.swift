import Foundation
import SwiftData

typealias TimerPreset = HoraSchemaV4.TimerPreset
typealias FocusSessionRecord = HoraSchemaV4.FocusSessionRecord
typealias Place = HoraSchemaV4.Place
typealias Category = HoraSchemaV4.Category
typealias DeviceRow = HoraSchemaV5.DeviceRow

nonisolated extension FocusSessionRecord {
    /// Stores `state` as the timeline payload and refreshes every derived field from it.
    /// The only place derived fields are written, so they can't drift from the payload.
    func apply(_ state: SessionState, calendar: Calendar = .current) {
        let end = state.finishedAt ?? state.lastEventDate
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
        stateData = (try? JSONEncoder.hora.encode(state)) ?? stateData
    }

    /// Decodes the full timeline. Only for the one session being shown or exported.
    var state: SessionState? {
        try? JSONDecoder.hora.decode(SessionState.self, from: stateData)
    }

    var pauseTally: PauseTally {
        PauseTally(takingBreak: pausesBreak, distracted: pausesDistracted, interrupted: pausesInterrupted, other: pausesOther, none: pausesUnlabelled)
    }

    /// The learner's/insights' view of this record, built from stored scalars only.
    var sample: SessionSample {
        SessionSample(
            id: id,
            label: label,
            labelKey: labelKey,
            plannedMinutes: plannedSeconds.map { $0 / 60 },
            focusedMinutes: focusedSeconds / 60,
            wallMinutes: wallSeconds / 60,
            start: startedAt,
            hour: startHour,
            weekday: weekday,
            placeID: placeID,
            pauseCount: pauseCount,
            pauses: pauseTally,
            categoryKey: categoryID?.uuidString,
            isPrivate: isPrivate
        )
    }

    /// Updates the payload's place too, so an export stays consistent with the column.
    func setPlace(_ id: UUID?) {
        placeID = id
        if var s = state {
            s.placeID = id
            stateData = (try? JSONEncoder.hora.encode(s)) ?? stateData
        }
    }

    // MARK: Fetch descriptors

    /// The fetch used to (re)build learning and insights. Only scalar columns are read (the
    /// timeline payload is never decoded). Not narrowed with `propertiesToFetch`: measured
    /// over 5,000 sessions, SwiftData's partial fetch was ~45% slower than full rows.
    static var sampleProjection: FetchDescriptor<FocusSessionRecord> {
        FetchDescriptor<FocusSessionRecord>(
            predicate: #Predicate { !$0.isBreak },
            sortBy: [SortDescriptor(\.startedAt)]
        )
    }

    /// Enough recent focus sessions to fill the five "Recent" rows after merging repeats.
    /// Rows removed from Recents are skipped by the query itself (indexed).
    static var recentDescriptor: FetchDescriptor<FocusSessionRecord> {
        var d = FetchDescriptor<FocusSessionRecord>(
            predicate: #Predicate { !$0.isBreak && !$0.hiddenFromRecents },
            sortBy: [SortDescriptor(\.finishedAt, order: .reverse)]
        )
        d.fetchLimit = 40
        return d
    }

    /// Every session that started in [start, end): one month of the calendar log.
    static func started(from start: Date, to end: Date) -> FetchDescriptor<FocusSessionRecord> {
        FetchDescriptor<FocusSessionRecord>(
            predicate: #Predicate { $0.startedAt >= start && $0.startedAt < end },
            sortBy: [SortDescriptor(\.startedAt)]
        )
    }

    static func byID(_ id: UUID) -> FetchDescriptor<FocusSessionRecord> {
        var d = FetchDescriptor<FocusSessionRecord>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return d
    }
}

nonisolated extension StartRequest {
    /// Starting a timer card (Timers screen, Apple Watch).
    init(card preset: TimerPreset) {
        self.init(label: preset.label == "Open-ended" ? "" : preset.label, minutes: preset.plannedMinutes, hueIndex: preset.hueIndex,
                  symbol: preset.symbol, categoryID: preset.categoryID, isPrivate: preset.isPrivate, alarm: preset.alarmChoice,
                  presetID: preset.id)
    }
}

nonisolated extension TimerPreset {
    /// Whether sessions started from this card ring as an alarm (V4's `alarmMode`).
    var alarmChoice: AlarmChoice {
        get { AlarmChoice(rawValue: alarmMode) ?? .default }
        set { alarmMode = newValue.rawValue }
    }

    /// The cards a fresh install starts with. Fixed IDs: seeding on two devices yields the
    /// same logical cards, which `StoreMaintenance.dedupe` collapses after sync.
    static let builtIns: [(id: UUID, label: String, minutes: Int, hue: Int, symbol: String)] = [
        (UUID(uuidString: "6B1A2C10-0001-4D2E-9A51-4B41524F5301")!, "Deep work", 50, 3, "brain.head.profile"),
        (UUID(uuidString: "6B1A2C10-0002-4D2E-9A51-4B41524F5301")!, "Inbox zero", 15, 5, "envelope"),
        (UUID(uuidString: "6B1A2C10-0003-4D2E-9A51-4B41524F5301")!, "Reading", 25, 0, "book"),
        (UUID(uuidString: "6B1A2C10-0004-4D2E-9A51-4B41524F5301")!, "Open-ended", 0, 2, "infinity"),
    ]
}

nonisolated extension Category {
    /// Starter categories, all renamable and deletable. Fixed ids, like the built-in cards.
    static let starters: [(id: UUID, name: String, hue: Int, symbol: String)] = [
        (UUID(uuidString: "6B1A2C10-1001-4D2E-9A51-4B41524F5301")!, "Work", 1, "briefcase.fill"),
        (UUID(uuidString: "6B1A2C10-1002-4D2E-9A51-4B41524F5301")!, "Study", 3, "graduationcap.fill"),
        (UUID(uuidString: "6B1A2C10-1003-4D2E-9A51-4B41524F5301")!, "Personal", 0, "person.fill"),
        (UUID(uuidString: "6B1A2C10-1004-4D2E-9A51-4B41524F5301")!, "Free time", 8, "leaf.fill"),
    ]

    /// Inserts the starters (createdAt fixed, so devices agree on dedupe winners).
    static func insertStarters(into context: ModelContext) {
        let base = Date(timeIntervalSinceReferenceDate: 0)
        for (i, c) in starters.enumerated() {
            context.insert(Category(id: c.id, name: c.name, hueIndex: c.hue, symbol: c.symbol, sortOrder: i,
                                    createdAt: base.addingTimeInterval(Double(i))))
        }
    }

    /// The starter that owns `hue`, used to map 1.0 data (colour only) onto categories.
    static func starterID(forHue hue: Int) -> UUID? {
        starters.first { $0.hue == hue }?.id
    }
}

enum HoraSchema {
    static var current: Schema { Schema(versionedSchema: HoraSchemaV5.self) }
}
