import Foundation

// The iPhone ↔ Apple Watch wire format. Compiled into the iOS app and the watch app (and
// the watch widget extension), so it is pure Foundation: no SwiftData, UIKit or WatchKit.
//
// Everything travels as one JSON `Data` value under `WatchWire.key` in a WatchConnectivity
// dictionary (application context, message, user info). Versioned (`v`) and tolerant:
// unknown fields are ignored, missing optional fields decode to defaults, and an unknown
// enum value from a newer build decodes to `.unknown` instead of failing the whole value.
// The iPhone is the single source of truth; the watch only shows snapshots and sends
// commands.

nonisolated enum WatchWire {
    /// Bumped only for changes an older build can't read correctly.
    static let version = 1
    /// The dictionary key that carries the JSON payload.
    static let key = "hora"

    static func encode<T: Encodable>(_ value: T) -> Data? {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return try? e.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(type, from: data)
    }

    /// The WatchConnectivity dictionary for `value` (empty if it can't be encoded).
    static func dictionary<T: Encodable>(_ value: T) -> [String: Any] {
        encode(value).map { [key: $0] } ?? [:]
    }

    static func decode<T: Decodable>(_ type: T.Type, fromDictionary dictionary: [String: Any]) -> T? {
        (dictionary[key] as? Data).flatMap { decode(type, from: $0) }
    }
}

// MARK: - Phone → watch

/// The running session as the watch shows it. Public copy only: a private session's name
/// and subtasks are already neutral ("Focus session", "Part 2"), its symbol a lock.
nonisolated struct WatchSession: Codable, Equatable, Sendable {
    var id: UUID
    var hueIndex: Int
    var symbol: String
    /// The same self-advancing clock the Live Activity uses (anchor date + frozen value).
    var state: FocusActivityState
    /// The timer rings as an alarm at zero (its own choice, else the iPhone's setting), so
    /// the watch rings too. Optional so contexts from older iPhone builds decode; nil = no.
    var rings: Bool?

    static func make(from s: SessionState, now: Date, rings: Bool = false) -> WatchSession {
        WatchSession(id: s.id, hueIndex: s.hueIndex, symbol: s.publicSymbol, state: FocusActivityState.make(from: s, now: now),
                     rings: rings ? true : nil)
    }
}

/// Something the watch can start: a timer card, a quick start, or Just 5.
nonisolated struct WatchStart: Codable, Equatable, Hashable, Sendable, Identifiable {
    nonisolated enum Kind: String, Codable, Sendable {
        /// A length chosen on the watch (the command carries the minutes).
        case card, quick, justFive, custom, unknown

        init(from decoder: any Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    var kind: Kind
    /// The card's or quick start's id (a fixed id for Just 5).
    var ref: UUID
    /// The name to show; empty for an unnamed quick start (the length is its name then).
    /// A private card's name is "Focus session".
    var title: String
    /// nil = count up.
    var minutes: Int?
    var hueIndex: Int
    var symbol: String
    var isPrivate: Bool?

    var id: String { "\(kind.rawValue).\(ref.uuidString)" }

    static let justFiveRef = UUID(uuidString: "6B1A2C10-3005-4D2E-9A51-4B41524F5301")!
    static var justFive: WatchStart {
        WatchStart(kind: .justFive, ref: justFiveRef, title: "Just 5 minutes", minutes: 5, hueIndex: 7, symbol: "leaf")
    }

    static let customRef = UUID(uuidString: "6B1A2C10-3006-4D2E-9A51-4B41524F5301")!
    static let customRange = 1...600
    /// A timer of a length picked on the watch.
    static func custom(minutes: Int) -> WatchStart {
        WatchStart(kind: .custom, ref: customRef, title: "", minutes: min(max(minutes, customRange.lowerBound), customRange.upperBound),
                   hueIndex: 3, symbol: "timer")
    }

    /// "25 min", "Count up".
    var lengthText: String { minutes.map { "\($0) min" } ?? "Count up" }

    /// The row's main line: the name, or the length for an unnamed quick start.
    var name: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? lengthText : trimmed
    }

    /// The row's second line (nil when the name already is the length).
    var detail: String? {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || kind == .justFive ? nil : lengthText
    }
}

/// Everything the watch shows, sent as the application context (latest wins) and, when the
/// watch is reachable, as a message for immediacy.
nonisolated struct WatchContext: Codable, Equatable, Sendable {
    var v: Int = WatchWire.version
    /// When the phone built it. A watch never replaces a newer context with an older one.
    var revision: Date
    var session: WatchSession?
    var starts: [WatchStart]
    /// The most recent watch commands the phone has handled (ids), so the watch can clear
    /// its "waiting for iPhone" state for queued ones.
    var handled: [UUID] = []

    init(revision: Date, session: WatchSession?, starts: [WatchStart], handled: [UUID] = []) {
        self.revision = revision
        self.session = session
        self.starts = starts
        self.handled = handled
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 1
        revision = try c.decodeIfPresent(Date.self, forKey: .revision) ?? .distantPast
        session = try? c.decodeIfPresent(WatchSession.self, forKey: .session)
        // One undecodable entry (from a newer build) drops only itself.
        starts = (try? c.decodeIfPresent([Lenient<WatchStart>].self, forKey: .starts))?.compactMap(\.value) ?? []
        handled = (try? c.decodeIfPresent([UUID].self, forKey: .handled)) ?? []
    }

    /// Equal apart from when it was built: what dedup compares.
    func sameContent(as other: WatchContext?) -> Bool {
        guard let other else { return false }
        return session == other.session && starts == other.starts && handled == other.handled
    }
}

// MARK: - Watch → phone

nonisolated struct WatchCommand: Codable, Equatable, Sendable {
    nonisolated enum Action: String, Codable, Sendable {
        case pause, resume, split, finish, start, unknown

        init(from decoder: any Decoder) throws {
            self = Action(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    var v: Int = WatchWire.version
    var id: UUID = UUID()
    var action: Action
    /// The session a pause/resume/split/finish is meant for: a command queued while the
    /// phone was out of reach never touches a different session.
    var sessionID: UUID?
    var startKind: WatchStart.Kind?
    var startRef: UUID?
    /// The length of a `.custom` start. Optional: older builds don't send it.
    var startMinutes: Int?
    var issuedAt: Date

    init(action: Action, sessionID: UUID? = nil, start: WatchStart? = nil, issuedAt: Date) {
        self.action = action
        self.sessionID = sessionID
        self.startKind = start?.kind
        self.startRef = start?.ref
        self.startMinutes = start?.kind == .custom ? start?.minutes : nil
        self.issuedAt = issuedAt
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 1
        id = try c.decode(UUID.self, forKey: .id)
        action = (try? c.decode(Action.self, forKey: .action)) ?? .unknown
        sessionID = try? c.decodeIfPresent(UUID.self, forKey: .sessionID)
        startKind = try? c.decodeIfPresent(WatchStart.Kind.self, forKey: .startKind)
        startRef = try? c.decodeIfPresent(UUID.self, forKey: .startRef)
        startMinutes = try? c.decodeIfPresent(Int.self, forKey: .startMinutes)
        issuedAt = try c.decodeIfPresent(Date.self, forKey: .issuedAt) ?? .distantPast
    }
}

/// The phone's answer to a command sent as a message.
nonisolated struct WatchReply: Codable, Equatable, Sendable {
    nonisolated enum Outcome: String, Codable, Sendable {
        case applied, ignored, failed, unknown

        init(from decoder: any Decoder) throws {
            self = Outcome(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    var v: Int = WatchWire.version
    var outcome: Outcome
    /// What happened, in public copy (e.g. "Paused.").
    var message: String?
    var context: WatchContext?
}

/// Decodes a `T` or nothing, so one bad array element doesn't sink the array.
nonisolated private struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: any Decoder) throws {
        value = try? T(from: decoder)
    }
}
