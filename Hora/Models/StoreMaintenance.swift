import Foundation
import SwiftData

/// Pure merge planning for rows that share a logical `id` (which CloudKit can't prevent:
/// two devices may each create "the same" row before they see each other's).
///
/// Every device must pick the same survivor, or two devices deduping at once could each
/// delete the other's copy and lose both. So the winner is decided only by synced data:
/// earliest `createdAt`, then smallest `instanceID` (random per row, never changes).
nonisolated enum DuplicatePlanner {
    struct Row: Equatable, Sendable {
        var id: UUID
        var createdAt: Date
        var instanceID: UUID
    }

    struct Group: Equatable, Sendable {
        var winner: UUID     // instanceID of the survivor
        var losers: [UUID]   // instanceIDs to merge into it and delete
    }

    static func plan(_ rows: [Row]) -> [Group] {
        Dictionary(grouping: rows, by: \.id).values
            .filter { $0.count > 1 }
            .map { group in
                let sorted = group.sorted(by: precedes)
                return Group(winner: sorted[0].instanceID, losers: sorted.dropFirst().map(\.instanceID))
            }
            .sorted { $0.winner.uuidString < $1.winner.uuidString }
    }

    static func precedes(_ a: Row, _ b: Row) -> Bool {
        if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
        return a.instanceID.uuidString < b.instanceID.uuidString
    }
}

/// Store upkeep that runs after migration and after synced changes arrive. Nonisolated:
/// the app runs it on a background context.
nonisolated enum StoreMaintenance {
    struct DedupeResult: Equatable {
        var presets = 0
        var sessions = 0
        var places = 0
        var categories = 0
        var total: Int { presets + sessions + places + categories }
    }

    // MARK: Migration

    /// Runs once, right after the V1 → V2 lightweight migration. The 1.0 scalar columns are
    /// kept exactly as stored (re-deriving them from the payload would round them to whole
    /// seconds, since the payload's dates are ISO 8601); only the new columns are filled in.
    ///
    /// 1.0 had colours but no categories: the starter categories are created and every
    /// session and card whose colour matches one is filed under it (the rest stay
    /// uncategorised). Nothing else changes.
    /// Works on `HoraSchemaV2`'s own types (the store is at V2 while this runs), never on
    /// the current ones. Duplicates are merged by the V2 → V3 stage that follows.
    static func backfillAfterV1Migration(_ context: ModelContext, calendar: Calendar = .current) throws {
        typealias V2 = HoraSchemaV2
        if try context.fetchCount(FetchDescriptor<V2.Category>()) == 0 {
            let base = Date(timeIntervalSinceReferenceDate: 0)
            for (i, c) in Category.starters.enumerated() {
                context.insert(V2.Category(id: c.id, name: c.name, hueIndex: c.hue, symbol: c.symbol, sortOrder: i,
                                           createdAt: base.addingTimeInterval(Double(i))))
            }
        }
        let starterNames = Dictionary(uniqueKeysWithValues: Category.starters.map { ($0.id, $0.name) })
        for record in try context.fetch(FetchDescriptor<V2.FocusSessionRecord>()) {
            if let cat = Category.starterID(forHue: record.hueIndex) {
                record.categoryID = cat
                record.categoryName = starterNames[cat] ?? ""
                record.categoryHue = record.hueIndex
            }
            record.instanceID = UUID()
            record.labelKey = LabelNormalizer.normalize(record.label)
            record.wallSeconds = max(record.focusedSeconds + record.pausedSeconds, record.finishedAt.timeIntervalSince(record.startedAt))
            record.startHour = calendar.component(.hour, from: record.startedAt)
            record.weekday = calendar.component(.weekday, from: record.startedAt)
            if let state = try? JSONDecoder.hora.decode(SessionState.self, from: record.stateData) {
                var tally = PauseTally()
                for p in state.pauses { tally.add(p.reason) }
                record.pauseCount = state.pauses.count
                record.pausesBreak = tally.takingBreak
                record.pausesDistracted = tally.distracted
                record.pausesInterrupted = tally.interrupted
                record.pausesOther = tally.other
                record.pausesUnlabelled = tally.none
                record.subtaskCount = state.subtasks.count
                record.noteCount = state.notes.count
                record.isBreak = state.isBreakSession
            }
        }
        for preset in try context.fetch(FetchDescriptor<V2.TimerPreset>()) {
            preset.instanceID = UUID()
            preset.categoryID = Category.starterID(forHue: preset.hueIndex)
        }
        for place in try context.fetch(FetchDescriptor<V2.Place>()) { place.instanceID = UUID() }
        try context.save()
    }

    // MARK: Dedupe

    /// Merges rows that share an `id`. Runs after migration and after synced changes arrive
    /// (not on every launch); presets and places are small.
    @discardableResult
    static func dedupe(_ context: ModelContext) throws -> DedupeResult {
        var result = DedupeResult()

        // Presets: keep the survivor, carry over the most recent use.
        let presets = try context.fetch(FetchDescriptor<TimerPreset>())
        for group in DuplicatePlanner.plan(presets.map { .init(id: $0.id, createdAt: $0.createdAt, instanceID: $0.instanceID) }) {
            guard let winner = presets.first(where: { $0.instanceID == group.winner }) else { continue }
            for loser in presets where group.losers.contains(loser.instanceID) {
                if let used = loser.lastUsedAt, used > (winner.lastUsedAt ?? .distantPast) { winner.lastUsedAt = used }
                context.delete(loser)
                result.presets += 1
            }
        }

        // Sessions: one pass over ids, then fetch only the duplicated ones.
        var seen = Set<UUID>(), dupes = Set<UUID>()
        for r in try context.fetch(FetchDescriptor<FocusSessionRecord>()) where !seen.insert(r.id).inserted { dupes.insert(r.id) }
        for id in dupes {
            let copies = try context.fetch(FetchDescriptor<FocusSessionRecord>(predicate: #Predicate { $0.id == id }))
            let rows = copies.map { DuplicatePlanner.Row(id: $0.id, createdAt: $0.startedAt, instanceID: $0.instanceID) }
            guard let group = DuplicatePlanner.plan(rows).first,
                  let winner = copies.first(where: { $0.instanceID == group.winner }) else { continue }
            for loser in copies where group.losers.contains(loser.instanceID) {
                if loser.savedToCalendar && !winner.savedToCalendar {
                    winner.savedToCalendar = true
                    winner.calendarEventIdentifier = winner.calendarEventIdentifier ?? loser.calendarEventIdentifier
                }
                context.delete(loser)
                result.sessions += 1
            }
        }

        // Places: same id → merge visits.
        let places = try context.fetch(FetchDescriptor<Place>())
        for group in DuplicatePlanner.plan(places.map { .init(id: $0.id, createdAt: $0.createdAt, instanceID: $0.instanceID) }) {
            guard let winner = places.first(where: { $0.instanceID == group.winner }) else { continue }
            for loser in places where group.losers.contains(loser.instanceID) {
                winner.visitCount = max(winner.visitCount, loser.visitCount)
                if winner.name.isEmpty { winner.name = loser.name }
                context.delete(loser)
                result.places += 1
            }
        }

        // Categories: same id → keep the survivor's edits; it stays archived only if both
        // copies were.
        let categories = try context.fetch(FetchDescriptor<Category>())
        for group in DuplicatePlanner.plan(categories.map { .init(id: $0.id, createdAt: $0.createdAt, instanceID: $0.instanceID) }) {
            guard let winner = categories.first(where: { $0.instanceID == group.winner }) else { continue }
            for loser in categories where group.losers.contains(loser.instanceID) {
                winner.isArchived = winner.isArchived && loser.isArchived
                context.delete(loser)
                result.categories += 1
            }
        }

        if result.total > 0 { try context.save() }
        return result
    }
}
