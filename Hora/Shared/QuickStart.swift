import Foundation

/// One chip in the Quick start row. Shared with the widget extension (via the snapshot) so
/// widgets and controls can offer the same starts.
nonisolated struct QuickStartEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: UUID
    /// nil = count up (open-ended).
    var minutes: Int?
    var hueIndex: Int
    var categoryID: UUID?
    var label: String

    init(id: UUID = UUID(), minutes: Int?, hueIndex: Int, categoryID: UUID? = nil, label: String = "") {
        self.id = id
        self.minutes = minutes
        self.hueIndex = hueIndex
        self.categoryID = categoryID
        self.label = label
    }

    var symbol: String { minutes == nil ? "infinity" : "timer" }

    var title: String {
        let time = minutes.map { "\($0) min" } ?? "Count up"
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? time : "\(trimmed) · \(time)"
    }
}

/// The ordered list of quick starts. Pure value with the editing rules; persisted by the
/// app as one JSON value.
nonisolated struct QuickStartList: Codable, Equatable, Sendable {
    static let limit = 8

    private(set) var entries: [QuickStartEntry]

    init(entries: [QuickStartEntry]) {
        self.entries = Array(entries.prefix(Self.limit))
    }

    /// Same as 1.0's fixed row: 5, 15, 25, 50 minutes and count up, same colours.
    static var defaults: QuickStartList {
        QuickStartList(entries: [
            QuickStartEntry(id: UUID(uuidString: "6B1A2C10-2001-4D2E-9A51-4B41524F5301")!, minutes: 5, hueIndex: 1),
            QuickStartEntry(id: UUID(uuidString: "6B1A2C10-2002-4D2E-9A51-4B41524F5301")!, minutes: 15, hueIndex: 3),
            QuickStartEntry(id: UUID(uuidString: "6B1A2C10-2003-4D2E-9A51-4B41524F5301")!, minutes: 25, hueIndex: 5),
            QuickStartEntry(id: UUID(uuidString: "6B1A2C10-2004-4D2E-9A51-4B41524F5301")!, minutes: 50, hueIndex: 7),
            QuickStartEntry(id: UUID(uuidString: "6B1A2C10-2005-4D2E-9A51-4B41524F5301")!, minutes: nil, hueIndex: 8),
        ])
    }

    var canAdd: Bool { entries.count < Self.limit }

    @discardableResult
    mutating func add(_ entry: QuickStartEntry) -> Bool {
        guard canAdd else { return false }
        entries.append(entry)
        return true
    }

    mutating func remove(id: UUID) { entries.removeAll { $0.id == id } }
    mutating func remove(atOffsets offsets: IndexSet) {
        for i in offsets.sorted(by: >) where entries.indices.contains(i) { entries.remove(at: i) }
    }

    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.sorted().map { entries[$0] }
        var rest = entries.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let before = source.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: max(0, min(rest.count, destination - before)))
        entries = rest
    }

    mutating func update(_ entry: QuickStartEntry) {
        guard let i = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[i] = entry
    }

    /// A deleted category no longer colours or files anything.
    mutating func detachCategory(_ id: UUID) {
        for i in entries.indices where entries[i].categoryID == id { entries[i].categoryID = nil }
    }

    mutating func reset() { self = .defaults }
}
