import Foundation

// Timer sync between one person's devices (1.2). This file is the pure part: what each
// device publishes, and how any number of those views merge into one answer. No storage,
// no clock of its own, so every rule is unit-tested.
//
// Each device writes only its own view (`DeviceTimerState`) to its own row in the private
// iCloud database, so two devices never fight over one record. Every device then merges
// its own view with the others' and must reach the same result from the same inputs:
//
//  - Same timer edited in two places: version vectors say whether one edit already
//    contains the other (take it whole) or they happened apart (the later edit's timeline
//    wins, ties by device id; parked thoughts from both are kept).
//  - A timer ended anywhere (finished, discarded, replaced) stays ended everywhere.
//  - Two different timers started apart: the one started later keeps running; the device
//    that was running the earlier one saves it to the log, ended when the later one began.
//  - One device "holds" the timer (Live Activity, alarm, end notification). Taking over is
//    a counter of its own, so it never conflicts with edits to the timer.

nonisolated enum TimerEndReason: String, Codable, Sendable {
    case finished, discarded, replaced
}

/// A timer that ended, kept for a while so every device learns it must not come back.
nonisolated struct EndedTimer: Codable, Equatable, Sendable {
    var id: UUID
    var endedAt: Date
    var reason: TimerEndReason
    /// The device that caused the end, and what it is ("iPhone", "iPad").
    var by: String
    var byKind: String
    /// The timer that replaced it, when `reason` is `.replaced`.
    var successor: UUID?
}

/// The running timer as one device sees it.
nonisolated struct TimerSnapshot: Codable, Equatable, Sendable {
    var session: SessionState
    /// Version vector: how many edits of this timer each device has made.
    var version: [String: Int]
    var editedAt: Date
    var editedBy: String
    /// The device showing the Live Activity and ringing the alarm.
    var holder: String
    var holderKind: String
    /// Goes up by one with every takeover; the highest claim holds (ties by device id).
    var holderClaim: Int
}

/// Everything one device publishes about the timer.
nonisolated struct DeviceTimerState: Codable, Equatable, Sendable {
    var device: String
    var deviceKind: String
    var current: TimerSnapshot?
    var ended: [EndedTimer] = []
}

/// Told to the person on a device whose timer was ended from somewhere else.
nonisolated struct TimerEndNotice: Equatable, Sendable, Identifiable {
    var id: UUID
    var label: String
    /// Neutral for a private timer: used outside the app (a notification).
    var publicLabel: String
    var reason: TimerEndReason
    var deviceKind: String
    var successorLabel: String?
    var successorPublicLabel: String?
    var endedAt: Date

    static let title = "Timer ended"

    /// "“Reading” ended because “Email” was started on your iPad."
    func message(ownKind: String, public isPublic: Bool = false) -> String {
        let name = "“\(isPublic ? publicLabel : label)”"
        let place = TimerMerge.place(kind: deviceKind, ownKind: ownKind)
        switch reason {
        case .finished: return "\(name) was finished on \(place)."
        case .discarded: return "\(name) was discarded on \(place)."
        case .replaced:
            let next = (isPublic ? successorPublicLabel : successorLabel).map { "“\($0)”" } ?? "another timer"
            return "\(name) ended because \(next) was started on \(place)."
        }
    }
}

// MARK: - Local edits

nonisolated extension DeviceTimerState {
    /// Records what this device's own controller now holds. Call after every local change;
    /// a no-op when nothing changed.
    mutating func recordLocal(_ session: SessionState?, now: Date) {
        if let s = session, !s.isFinished {
            if var snap = current, snap.session.id == s.id {
                guard snap.session != s else { return }
                let resumedHere = s.isRunning && !snap.session.isRunning
                snap.session = s
                snap.version[device, default: 0] += 1
                snap.editedAt = now
                snap.editedBy = device
                current = snap
                // Resuming on a device brings the Live Activity and alarm to it.
                if resumedHere { claimHold() }
            } else {
                if let old = current {
                    markEnded(old.session.id, at: now, reason: .replaced, successor: s.id)
                }
                current = TimerSnapshot(session: s, version: [device: 1], editedAt: now, editedBy: device,
                                        holder: device, holderKind: deviceKind, holderClaim: 1)
            }
        } else {
            if let s = session {
                markEnded(s.id, at: s.finishedAt ?? now, reason: .finished)
                if current?.session.id == s.id { current = nil }
            } else if let old = current {
                markEnded(old.session.id, at: now, reason: .discarded)
                current = nil
            }
        }
    }

    /// Makes this device the holder of the running timer. Returns false if it already was.
    @discardableResult
    mutating func claimHold() -> Bool {
        guard var snap = current, snap.holder != device else { return false }
        snap.holder = device
        snap.holderKind = deviceKind
        snap.holderClaim += 1
        current = snap
        return true
    }

    var isHolding: Bool { current.map { $0.holder == device } ?? true }

    mutating func markEnded(_ id: UUID, at date: Date, reason: TimerEndReason, successor: UUID? = nil) {
        guard !ended.contains(where: { $0.id == id }) else { return }
        ended.append(EndedTimer(id: id, endedAt: date, reason: reason, by: device, byKind: deviceKind, successor: successor))
    }
}

// MARK: - Merge

nonisolated enum TimerMerge {
    /// Ended timers are remembered this long, and at most this many.
    static let endedLifetime: TimeInterval = 30 * 86_400
    static let endedLimit = 40
    /// A row its device hasn't written for this long no longer counts as "running there".
    /// Shorter than `endedLifetime`, so a timer ended elsewhere can't come back from a
    /// device that was never told.
    static let staleRowAge: TimeInterval = 21 * 86_400

    enum Order: Equatable { case equal, ahead, behind, concurrent }

    struct Result: Equatable {
        /// This device's new view.
        var state: DeviceTimerState
        /// Sessions this device was running that lost to a later one: already finished
        /// (cut at the moment the later one started), to be saved to the log.
        var toArchive: [SessionState] = []
        var notices: [TimerEndNotice] = []
    }

    static func compare(_ a: [String: Int], _ b: [String: Int]) -> Order {
        var ahead = false, behind = false
        for key in Set(a.keys).union(b.keys) {
            let x = a[key] ?? 0, y = b[key] ?? 0
            if x > y { ahead = true } else if x < y { behind = true }
        }
        switch (ahead, behind) {
        case (false, false): return .equal
        case (true, false): return .ahead
        case (false, true): return .behind
        case (true, true): return .concurrent
        }
    }

    /// Two views of the same timer → one. Symmetric: `combine(a, b) == combine(b, a)`.
    static func combine(_ a: TimerSnapshot, _ b: TimerSnapshot) -> TimerSnapshot {
        var out: TimerSnapshot
        let order = compare(a.version, b.version)
        if order == .ahead {
            out = a
        } else if order == .behind {
            out = b
        } else if a.session == b.session {
            out = editPrecedes(a, b) ? b : a
        } else {
            // Edited apart: the later edit's timeline wins; thoughts parked on either are kept.
            let (winner, loser) = editPrecedes(a, b) ? (b, a) : (a, b)
            out = winner
            let have = Set(winner.session.notes.map(\.id))
            out.session.notes = (winner.session.notes + loser.session.notes.filter { !have.contains($0.id) })
                .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        }
        out.version = a.version.merging(b.version) { max($0, $1) }
        let holder = (a.holderClaim, a.holder) < (b.holderClaim, b.holder) ? b : a
        out.holder = holder.holder
        out.holderKind = holder.holderKind
        out.holderClaim = holder.holderClaim
        return out
    }

    private static func editPrecedes(_ a: TimerSnapshot, _ b: TimerSnapshot) -> Bool {
        (a.editedAt, a.editedBy) < (b.editedAt, b.editedBy)
    }

    /// Merges this device's view with the other devices'.
    /// - Parameter isArchived: whether a session with this id is already in the log (a row
    ///   from a device that was away for long may still call it running).
    static func merge(local: DeviceTimerState, remotes: [DeviceTimerState], isArchived: (UUID) -> Bool = { _ in false }, now: Date) -> Result {
        // 1. Ended anywhere = ended. The earliest report wins, so every device says the same.
        var endedByID: [UUID: EndedTimer] = [:]
        for e in local.ended + remotes.flatMap(\.ended) {
            if let have = endedByID[e.id], (have.endedAt, have.by) <= (e.endedAt, e.by) { continue }
            endedByID[e.id] = e
        }

        // 2. Every view of every timer still running, merged per timer.
        var running: [UUID: TimerSnapshot] = [:]
        func add(_ snap: TimerSnapshot?, isLocal: Bool) {
            guard let snap, !snap.session.isFinished, endedByID[snap.session.id] == nil else { return }
            if !isLocal, local.current?.session.id != snap.session.id, isArchived(snap.session.id) { return }
            running[snap.session.id] = running[snap.session.id].map { combine($0, snap) } ?? snap
        }
        add(local.current, isLocal: true)
        for r in remotes { add(r.current, isLocal: false) }

        // 3. One timer runs: the one started last.
        let winner = running.values.max { ($0.session.startedAt, $0.session.id.uuidString) < ($1.session.startedAt, $1.session.id.uuidString) }

        var result = Result(state: local)
        if let mine = local.current, mine.session.id != winner?.session.id {
            let session = mine.session
            if let e = endedByID[session.id] {
                // Ended from another device.
                if e.by != local.device {
                    let next = e.reason == .replaced ? (e.successor.flatMap { running[$0] } ?? winner) : nil
                    result.notices.append(notice(for: session, reason: e.reason, kind: e.byKind, successor: next?.session, at: e.endedAt))
                }
            } else if let winner, let merged = running[session.id] {
                // Lost to a timer started later elsewhere: this device files it, cut at
                // that start, so no time is counted twice.
                let cut = merged.session.endedEarly(at: winner.session.startedAt)
                if cut.focused(at: now) >= 1 { result.toArchive.append(cut) }
                endedByID[session.id] = EndedTimer(id: session.id, endedAt: cut.finishedAt ?? winner.session.startedAt, reason: .replaced,
                                                   by: winner.holder, byKind: winner.holderKind, successor: winner.session.id)
                result.notices.append(notice(for: session, reason: .replaced, kind: winner.holderKind, successor: winner.session,
                                             at: winner.session.startedAt))
            }
        }

        result.state.current = winner
        result.state.ended = prune(Array(endedByID.values), now: now)
        return result
    }

    static func prune(_ ended: [EndedTimer], now: Date) -> [EndedTimer] {
        let kept = ended.filter { now.timeIntervalSince($0.endedAt) < endedLifetime }
            .sorted { ($0.endedAt, $0.id.uuidString) < ($1.endedAt, $1.id.uuidString) }
        return Array(kept.suffix(endedLimit))
    }

    private static func notice(for s: SessionState, reason: TimerEndReason, kind: String, successor: SessionState?, at date: Date) -> TimerEndNotice {
        TimerEndNotice(id: s.id, label: s.displayLabel, publicLabel: s.publicLabel, reason: reason, deviceKind: kind,
                       successorLabel: successor?.displayLabel, successorPublicLabel: successor?.publicLabel, endedAt: date)
    }

    /// "your iPad", "your other iPhone", "another device".
    static func place(kind: String, ownKind: String) -> String {
        guard !kind.isEmpty else { return "another device" }
        return kind == ownKind ? "your other \(kind)" : "your \(kind)"
    }
}

// MARK: - Ending a session in the past

nonisolated extension SessionState {
    /// This session finished at `date`, with everything after it cut away (used when a
    /// timer started later on another device takes over). Parked thoughts are all kept.
    func endedEarly(at date: Date) -> SessionState {
        let t = max(date, startedAt)
        var s = self
        s.runs = runs.compactMap { r in
            guard r.start < t else { return nil }
            var r = r
            if (r.end ?? .distantFuture) > t { r.end = t }
            return r
        }
        if s.runs.isEmpty { s.runs = [RunSegment(start: startedAt, end: startedAt)] }
        s.pauses = pauses.compactMap { p in
            guard p.start < t else { return nil }
            var p = p
            if (p.end ?? .distantFuture) > t { p.end = t }
            return p
        }
        let total = s.runs.reduce(0) { $0 + max(0, ($1.end ?? t).timeIntervalSince($1.start)) }
        s.subtasks = subtasks.enumerated().compactMap { i, sub in
            guard i == 0 || sub.startedAt < t else { return nil }
            var sub = sub
            if (sub.endedAt ?? .distantFuture) > t {
                sub.endedAt = t
                sub.focusedAtEnd = total
            }
            sub.focusedAtStart = min(sub.focusedAtStart, total)
            return sub
        }
        s.finishedAt = t
        return s
    }
}

// MARK: - Settings that follow you

/// A value with when and where it was last changed: the latest change wins on every device.
nonisolated struct Stamped<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    var value: Value
    var at: Date
    var by: String

    func precedes(_ other: Stamped) -> Bool { (at, by) < (other.at, other.by) }
}

/// The few settings that sync (so the same Quick starts and daily target are on every
/// device). A field is nil until it is changed by hand somewhere, so a fresh install's
/// defaults never overwrite what another device has.
nonisolated struct SyncedSettings: Codable, Equatable, Sendable {
    var quickStarts: Stamped<QuickStartList>?
    var dailyTarget: Stamped<Int>?

    static func merge(_ all: [SyncedSettings]) -> SyncedSettings {
        func latest<V>(_ path: KeyPath<SyncedSettings, Stamped<V>?>) -> Stamped<V>? {
            all.compactMap { $0[keyPath: path] }.max { $0.precedes($1) }
        }
        return SyncedSettings(quickStarts: latest(\.quickStarts), dailyTarget: latest(\.dailyTarget))
    }
}
