import Foundation
import Observation

// MARK: - Persistence of the in-flight session

/// Stores the single active session so it can be restored after the app is killed.
nonisolated protocol ActiveSessionPersisting: Sendable {
    func load() -> SessionState?
    func save(_ state: SessionState?)
    /// Blocks until every pending write has reached disk. Call before the process may be
    /// suspended (backgrounding, the end of an App Intent).
    func flush()
}

nonisolated extension ActiveSessionPersisting {
    func flush() {}
}

/// JSON file, in the shared App Group container when there is one (so App Intents and
/// widgets can read it), else Application Support. Small, independent of SwiftData.
///
/// Writes are skipped when the state didn't change, and happen off the calling thread on a
/// serial queue, atomically. `load()` returns the latest saved value even if its write is
/// still in flight, and re-reads the file otherwise (another process may have written it).
nonisolated final class FileActiveSessionStore: ActiveSessionPersisting, @unchecked Sendable {
    let url: URL
    private let queue = DispatchQueue(label: "eu.aquark.hora.active-session-writer", qos: .utility)
    private let lock = NSLock()
    /// What the file holds (or will hold once queued writes land). `nil` = unknown.
    private var known: SessionState??
    private var inFlight = 0
    /// Number of times the file was actually written or removed. For tests.
    private(set) var writeCount = 0

    static let fileName = "active-session.json"

    init(url: URL? = nil) {
        self.url = url ?? Self.defaultURL()
    }

    /// App Group container when available, migrating a file left in Application Support by
    /// older versions; Application Support otherwise.
    static func defaultURL(fileManager: FileManager = .default) -> URL {
        let legacyDir = (try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fileManager.temporaryDirectory
        let legacy = legacyDir.appendingPathComponent(fileName)
        guard let group = SharedContainer.directory(fileManager: fileManager) else { return legacy }
        let target = group.appendingPathComponent(fileName)
        migrateLegacyFile(from: legacy, to: target, fileManager: fileManager)
        return target
    }

    /// Moves `legacy` to `target` unless `target` already exists and is newer. Never loses
    /// the file: copies first, removes the original only after the copy succeeded.
    static func migrateLegacyFile(from legacy: URL, to target: URL, fileManager: FileManager = .default) {
        guard fileManager.fileExists(atPath: legacy.path) else { return }
        if fileManager.fileExists(atPath: target.path) {
            let date: (URL) -> Date = { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
            guard date(legacy) > date(target) else {
                try? fileManager.removeItem(at: legacy)
                return
            }
            guard let data = try? Data(contentsOf: legacy),
                  (try? data.write(to: target, options: .atomic)) != nil else { return }
            try? fileManager.removeItem(at: legacy)
            return
        }
        do {
            try fileManager.copyItem(at: legacy, to: target)
            try fileManager.removeItem(at: legacy)
        } catch {
            // Leave the legacy file where it is; the next launch tries again.
        }
    }

    func load() -> SessionState? {
        lock.lock()
        if inFlight > 0, let known {
            lock.unlock()
            return known
        }
        lock.unlock()
        let state = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder.hora.decode(SessionState.self, from: $0) }
        lock.withLock { if inFlight == 0 { known = .some(state) } }
        return state
    }

    func save(_ state: SessionState?) {
        lock.lock()
        if let known, known == state {
            lock.unlock()
            return
        }
        known = .some(state)
        inFlight += 1
        lock.unlock()
        let url = url
        queue.async { [self] in
            if let state, let data = try? JSONEncoder.hora.encode(state) {
                try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } else {
                try? FileManager.default.removeItem(at: url)
            }
            lock.withLock {
                inFlight -= 1
                writeCount += 1
            }
        }
    }

    func flush() {
        queue.sync {}
    }
}

nonisolated final class InMemoryActiveSessionStore: ActiveSessionPersisting, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?

    init(_ state: SessionState? = nil) {
        stored = state.flatMap { try? JSONEncoder.hora.encode($0) }
    }

    func load() -> SessionState? {
        lock.withLock { stored.flatMap { try? JSONDecoder.hora.decode(SessionState.self, from: $0) } }
    }

    func save(_ state: SessionState?) {
        lock.withLock { stored = state.flatMap { try? JSONEncoder.hora.encode($0) } }
    }
}

nonisolated extension JSONEncoder {
    static var hora: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }
}

nonisolated extension JSONDecoder {
    static var hora: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

// MARK: - Observers

/// Moments worth a haptic or a sound while the app is in the foreground.
nonisolated enum SessionEvent: Equatable, Sendable {
    case reachedZero
    case intervalChime(minutes: Int)
    case quickStartElapsed
}

/// Anything that wants to react to session changes: local notifications, the Live
/// Activity, the widget snapshot.
protocol SessionObserver: AnyObject {
    func sessionDidChange(_ state: SessionState?, now: Date)
}

// MARK: - Controller

/// Owns the one active session. Wraps the pure `SessionState` maths with a time source,
/// persistence and observers. Only one session runs at a time: this keeps restore,
/// notifications and the calendar story unambiguous.
@Observable
final class SessionController {
    private(set) var state: SessionState?
    /// Whether the countdown has passed zero. Updated by `tick()` only when it flips, so the
    /// few views that change look at the zero crossing re-render once, not every tick.
    private(set) var isInOvertime = false
    /// The instant of the latest tick or change. Not observed: views that show a running
    /// clock use `TimelineView`, so ticking never invalidates whole screens.
    @ObservationIgnored private(set) var now: Date

    /// Interval for gentle haptic chimes, in minutes. 0 = off.
    var chimeIntervalMinutes: Int = 0

    @ObservationIgnored let timeSource: any TimeSource
    @ObservationIgnored private let store: any ActiveSessionPersisting
    @ObservationIgnored private var observers: [any SessionObserver] = []
    @ObservationIgnored var onEvent: ((SessionEvent) -> Void)?
    @ObservationIgnored private var lastChimeIndex = 0
    @ObservationIgnored private var zeroAnnounced = false
    @ObservationIgnored private var tickTask: Task<Void, Never>?

    init(timeSource: any TimeSource = SystemTimeSource(), store: any ActiveSessionPersisting = FileActiveSessionStore()) {
        self.timeSource = timeSource
        self.store = store
        self.now = timeSource.now()
        restore()
    }

    var hasActiveSession: Bool { state.map { !$0.isFinished } ?? false }

    /// Puts `new` where `old` was (same place in the order), and tells it the state.
    func replaceObserver(_ old: any SessionObserver, with new: any SessionObserver) {
        if let i = observers.firstIndex(where: { $0 === old }) {
            observers[i] = new
        } else {
            observers.append(new)
        }
        new.sessionDidChange(state, now: now)
    }

    func addObserver(_ observer: any SessionObserver) {
        observers.append(observer)
        observer.sessionDidChange(state, now: now)
    }

    // MARK: Lifecycle

    /// Loads a persisted session. Thresholds already passed while the app was dead are
    /// marked as announced so we don't buzz on launch for something that happened earlier.
    func restore() {
        let loaded = store.load()
        if loaded != state { state = loaded }
        now = timeSource.now()
        resetAnnouncements()
        updateOvertimeFlag()
    }

    /// Waits for the active-session file to be written.
    func flushPersistence() {
        store.flush()
    }

    /// Starts a session. With `replacing`, the active session (if any) is dropped in the same
    /// change: the caller has already archived it (or chose to discard it), so observers see
    /// one transition (old → new) and the file is written once.
    @discardableResult
    func start(label: String, plannedMinutes: Double?, hueIndex: Int, symbol: String, isQuickStart: Bool = false, isBreak: Bool = false, categoryID: UUID? = nil, isPrivate: Bool = false, alarm: AlarmChoice = .default, placeID: UUID? = nil, replacing: Bool = false) -> SessionState? {
        guard replacing || !hasActiveSession else { return nil }
        now = timeSource.now()
        var s = SessionState.start(
            label: label,
            plannedDuration: plannedMinutes.map { $0 * 60 },
            hueIndex: hueIndex,
            symbol: symbol,
            isQuickStart: isQuickStart,
            isBreak: isBreak,
            categoryID: categoryID,
            isPrivate: isPrivate,
            alarm: alarm,
            at: now
        )
        s.placeID = placeID
        state = s
        resetAnnouncements()
        commit()
        return s
    }

    func pause() { mutate { $0.pause(at: $1) } }
    func resume() { mutate { $0.resume(at: $1) } }
    func togglePause() { mutate { $0.togglePause(at: $1) } }
    func split(nextName: String = "") { mutate { $0.split(at: $1, nextName: nextName) } }
    func setLabel(_ label: String) { mutate { s, _ in s.label = label } }
    func setPauseReason(_ reason: PauseReason?, pauseID: UUID? = nil) { mutate { s, _ in s.setPauseReason(reason, pauseID: pauseID) } }
    func renameSubtask(_ id: UUID, to name: String) { mutate { s, _ in s.renameSubtask(id, to: name) } }
    func addNote(_ text: String) { mutate { $0.addNote(text, at: $1) } }
    func removeNote(_ id: UUID) { mutate { s, _ in s.removeNote(id) } }
    func setPlace(_ id: UUID?) { mutate { s, _ in s.placeID = id } }
    /// Keeps the name off public surfaces (see `SessionState.publicLabel`).
    func setPrivate(_ on: Bool) { mutate { s, _ in s.isPrivate = on ? true : nil } }
    /// This session's own alarm choice (Default clears it). Observers reschedule or cancel.
    func setAlarm(_ choice: AlarmChoice) { mutate { s, _ in s.alarm = choice.explicit } }
    /// Changes what the running session is for; its colour follows the category.
    func setCategory(_ id: UUID?, hueIndex: Int?) {
        mutate { s, _ in
            s.categoryID = id
            if let hueIndex { s.hueIndex = hueIndex }
        }
    }

    func keepGoing(addingMinutes minutes: Double?) {
        mutate { s, t in
            s.keepGoing(addingMinutes: minutes, at: t)
            s.isQuickStart = false
        }
        resetAnnouncements()
    }

    /// Starts the running timer again from now (see `SessionState.restart`).
    func restart() {
        mutate { $0.restart(at: $1) }
        resetAnnouncements()
    }

    /// Finishes the session. The finished state stays persisted until `clearFinished()`
    /// is called after it was archived, so a crash in between loses nothing.
    @discardableResult
    func finish() -> SessionState? {
        mutate { $0.finish(at: $1) }
        return state
    }

    func clearFinished() {
        guard state?.isFinished == true else { return }
        state = nil
        commit()
    }

    /// Installs the session another device reported (timer sync): saved and broadcast like
    /// any change, without counting as an edit made here.
    func adopt(_ remote: SessionState?) {
        guard remote != state else { return }
        state = remote
        now = timeSource.now()
        resetAnnouncements()
        commit()
    }

    /// Discards everything, used by "Delete all data".
    func reset() {
        state = nil
        commit()
    }

    // MARK: Ticking (display + foreground events only — never used for the maths)

    func tick() {
        now = timeSource.now()
        updateOvertimeFlag()
        guard let s = state, !s.isFinished else { return }

        if !zeroAnnounced, s.isOvertime(at: now) {
            zeroAnnounced = true
            onEvent?(s.isQuickStart ? .quickStartElapsed : .reachedZero)
        }
        if chimeIntervalMinutes > 0, s.isRunning {
            let index = Int(s.focused(at: now) / Double(chimeIntervalMinutes * 60))
            if index > lastChimeIndex {
                lastChimeIndex = index
                onEvent?(.intervalChime(minutes: index * chimeIntervalMinutes))
            }
        }
    }

    func startTicking(every interval: Duration = .milliseconds(500)) {
        guard tickTask == nil else { return }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }

    /// Re-sends the current state to observers (e.g. after notification permission is granted).
    func broadcast() {
        now = timeSource.now()
        for o in observers { o.sessionDidChange(state, now: now) }
    }

    #if DEBUG
    /// Installs an arbitrary state (used to stage screenshots and demos).
    func debugInstall(_ s: SessionState) {
        state = s
        now = timeSource.now()
        resetAnnouncements()
        commit()
    }
    #endif

    // MARK: Internals

    private func mutate(_ body: (inout SessionState, Date) -> Void) {
        guard var s = state else { return }
        now = timeSource.now()
        body(&s, now)
        state = s
        commit()
    }

    private func commit() {
        updateOvertimeFlag()
        store.save(state)
        for o in observers { o.sessionDidChange(state, now: now) }
    }

    private func updateOvertimeFlag() {
        let over = state.map { !$0.isFinished && $0.isOvertime(at: now) } ?? false
        if over != isInOvertime { isInOvertime = over }
    }

    private func resetAnnouncements() {
        guard let s = state else {
            zeroAnnounced = false
            lastChimeIndex = 0
            return
        }
        zeroAnnounced = s.isOvertime(at: now)
        if chimeIntervalMinutes > 0 {
            lastChimeIndex = Int(s.focused(at: now) / Double(chimeIntervalMinutes * 60))
        } else {
            lastChimeIndex = 0
        }
    }

    /// Call after changing `chimeIntervalMinutes` so we don't fire a backlog of chimes.
    func chimeIntervalDidChange() {
        guard let s = state, chimeIntervalMinutes > 0 else { lastChimeIndex = 0; return }
        lastChimeIndex = Int(s.focused(at: timeSource.now()) / Double(chimeIntervalMinutes * 60))
    }
}
