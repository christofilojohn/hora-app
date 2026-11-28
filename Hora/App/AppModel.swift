import Foundation
import Observation
import SwiftData
import UIKit
import UserNotifications
import WidgetKit

enum AppTab: String, Hashable {
    case timers, insights, settings
}

struct SummaryRoute: Identifiable, Equatable {
    let id: UUID
    /// Shown right after finishing (vs. opened from history).
    var justFinished: Bool
}

/// Where the store came from at launch, for Settings.
struct StoreInfo: Equatable {
    var mode: HoraStore.Mode = .local
    var problem: HoraStore.SyncProblem?
    var storeError: String?
    /// The sync setting the store was opened with (turning it off applies on the next launch).
    var syncRequestedAtLaunch = false

    init(mode: HoraStore.Mode = .local, problem: HoraStore.SyncProblem? = nil, storeError: String? = nil, syncRequestedAtLaunch: Bool = false) {
        self.mode = mode
        self.problem = problem
        self.storeError = storeError
        self.syncRequestedAtLaunch = syncRequestedAtLaunch
    }

    init(_ setup: HoraStore.Setup, syncRequested: Bool) {
        self.init(mode: setup.mode, problem: setup.problem, storeError: setup.storeError, syncRequestedAtLaunch: syncRequested)
    }
}

/// The app's coordinator: wires the engine to persistence and services, and holds the
/// small amount of UI routing state shared across tabs.
@Observable
final class AppModel {
    let controller: SessionController
    let speech = SpeechService()
    let calendar = CalendarService()
    let location: LocationService
    let notifications = NotificationService()
    let learning: LearningService
    let liveActivities = LiveActivityService()
    let alarms: AlarmService
    let explainers: ExplainerCenter
    private(set) var sync: SyncMonitor
    let suggestions: SuggestionService
    private(set) var timerSync: TimerSyncService
    private(set) var container: ModelContainer
    private(set) var storeInfo: StoreInfo
    /// Goes up when the store was reopened while running (iCloud sync turned on): the
    /// views are rebuilt on the new store.
    private(set) var storeGeneration = 0
    /// Stores replaced while running. Never closed: rows still held somewhere stay valid,
    /// and nothing writes to them again.
    @ObservationIgnored private var retiredContainers: [ModelContainer] = []

    var selectedTab: AppTab = .timers
    var showFocus = false
    var summary: SummaryRoute?
    var banner: String?
    /// The running timer was ended from another device: shown once, as an alert.
    var endNotice: TimerEndNotice?
    var showIntro = false
    /// Opens Settings → Learn (debug launch argument).
    var openLearn = false
    /// Opens Settings → Categories (debug launch argument).
    var openCategories = false
    /// Opens Settings → Places (debug launch argument).
    var openPlaces = false
    /// Opens Settings → Privacy Policy (debug launch argument).
    var openPrivacyPolicy = false
    /// Opens the new-timer sheet pre-filled (used by debug launch arguments).
    var pendingNewTimerLabel: String?
    /// Opens Edit Timer for the card with this name (debug launch argument).
    var pendingEditTimerLabel: String?

    /// Opens the new-timer sheet on Timers (⌘N).
    func requestNewTimer() {
        selectedTab = .timers
        if pendingNewTimerLabel == nil { pendingNewTimerLabel = "" }
    }

    // MARK: Settings (UserDefaults-backed)

    @ObservationIgnored private let defaults: UserDefaults

    var autoSaveToCalendar: Bool {
        didSet { defaults.set(autoSaveToCalendar, forKey: Keys.autoSave) }
    }

    var locationLearning: Bool {
        didSet { defaults.set(locationLearning, forKey: Keys.location) }
    }

    var chimeMinutes: Int {
        didSet {
            defaults.set(chimeMinutes, forKey: Keys.chime)
            controller.chimeIntervalMinutes = chimeMinutes
            controller.chimeIntervalDidChange()
        }
    }

    var hasSeenLocationExplainer: Bool {
        didSet { defaults.set(hasSeenLocationExplainer, forKey: Keys.locationExplainer) }
    }

    /// The user's choice. Turning it on reopens the store at once (`turnOnSyncNow`); turning
    /// it off takes effect the next time Hora starts.
    var iCloudSyncEnabled: Bool {
        didSet { defaults.set(iCloudSyncEnabled, forKey: Keys.iCloudSync) }
    }

    var hasSeenIntro: Bool {
        didSet { defaults.set(hasSeenIntro, forKey: Keys.seenIntro) }
    }

    /// The Quick start row (one JSON value in defaults; follows you with iCloud sync on).
    var quickStarts: QuickStartList {
        didSet {
            if let data = try? JSONEncoder().encode(quickStarts) { defaults.set(data, forKey: Keys.quickStarts) }
            if quickStarts != oldValue { timerSync.quickStartsChanged(quickStarts) }
            publishWidgetSnapshot()
            watchLink?.listsMayHaveChanged()
        }
    }

    /// Which calendar sessions go to (device-local; one JSON value in defaults).
    var calendarPrefs: CalendarPreferences {
        didSet {
            if let data = try? JSONEncoder().encode(calendarPrefs) { defaults.set(data, forKey: Keys.calendarPrefs) }
        }
    }

    /// Which calendar each saved session went to (device-local, bounded).
    @ObservationIgnored private(set) var calendarLog: CalendarSaveLog {
        didSet {
            if let data = try? JSONEncoder().encode(calendarLog) { defaults.set(data, forKey: Keys.calendarLog) }
        }
    }

    @ObservationIgnored private var pendingCalendarChoice: (() -> Void)?

    /// "Set a timer for …?" notifications learned from your routine. Off by default.
    var suggestTimers: Bool {
        didSet {
            defaults.set(suggestTimers, forKey: Keys.suggestTimers)
            refreshSuggestions()
        }
    }

    /// An AlarmKit alarm when a countdown ends, instead of the plain notification. Off by
    /// default; turned on through its card, which asks for permission.
    var alarmOnTimeUp: Bool {
        didSet {
            defaults.set(alarmOnTimeUp, forKey: Keys.alarmOnTimeUp)
            alarms.enabled = effectiveAlarmOn
            controller.broadcast()
        }
    }

    /// The Live Activity's Pause/Resume button works while the device is locked. On by
    /// default; off makes it ask for an unlock first.
    var pauseFromLockScreen: Bool {
        didSet {
            defaults.set(pauseFromLockScreen, forKey: Keys.pauseFromLockScreen)
            liveActivities.allowsLockControl = pauseFromLockScreen
            controller.broadcast()
        }
    }

    /// What the active Focus filter changes (persisted; `.inactive` without one).
    var focusOverrides: FocusOverrides {
        didSet {
            guard focusOverrides != oldValue else { return }
            focusOverrides.save(defaults)
            alarms.enabled = effectiveAlarmOn
            controller.broadcast()
            refreshSuggestions()
        }
    }

    /// Re-read the system's active filter when the app becomes active (off in tests).
    @ObservationIgnored var readsSystemFocusFilter = false
    /// Set by the `-focusFilter` debug argument: the simulated filter stays put.
    @ObservationIgnored var focusFilterPinned = false

    // MARK: Effective settings (the user's setting, overridden by an active Focus filter)

    var effectiveAlarmOn: Bool { focusOverrides.alarmOn(setting: alarmOnTimeUp) }
    var effectiveSuggestionsOn: Bool { focusOverrides.suggestionsOn(setting: suggestTimers) }
    /// The Focus filter's category for new timers, if it still exists.
    var focusDefaultCategoryID: UUID? { focusOverrides.defaultCategory { category(id: $0) != nil } }
    var focusPrivateByDefault: Bool { focusOverrides.privateByDefault }

    /// Soft daily focus target in minutes; 0 = off (the default), else 2–8 h
    /// (`DailyTarget.normalize`).
    var dailyTargetMinutes: Int {
        didSet {
            defaults.set(dailyTargetMinutes, forKey: Keys.dailyTarget)
            if dailyTargetMinutes != oldValue { timerSync.dailyTargetChanged(dailyTargetMinutes) }
            publishWidgetSnapshot()
        }
    }

    /// When to ask for an App Store rating (see `ReviewPrompt`).
    private(set) var reviewPrompt: ReviewPrompt {
        didSet {
            if let data = try? JSONEncoder().encode(reviewPrompt) { defaults.set(data, forKey: Keys.reviewPrompt) }
        }
    }
    /// Automation keeps the prompt away (it always shows in development builds).
    @ObservationIgnored var reviewPromptSuppressed = false
    @ObservationIgnored var appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    /// Call when the summary of a just-finished session closes. True (once) when this is
    /// the moment to ask for a rating: nothing running, and the rules in `ReviewPrompt`.
    func takeReviewRequest() -> Bool {
        let now = controller.timeSource.now()
        guard !reviewPromptSuppressed, !controller.hasActiveSession, reviewPrompt.shouldAsk(version: appVersion, now: now) else { return false }
        reviewPrompt.markAsked(version: appVersion, now: now)
        return true
    }

    enum Keys {
        static let reviewPrompt = "reviewPrompt"
        static let autoSave = "autoSaveToCalendar"
        static let location = "locationLearning"
        static let chime = "chimeMinutes"
        static let locationExplainer = "hasSeenLocationExplainer"
        static let seededPresets = "seededDefaultPresets"
        static let iCloudSync = "iCloudSyncEnabled"
        static let seenIntro = "hasSeenIntro"
        static let dailyTarget = "dailyTargetMinutes"
        static let quickStarts = "quickStarts"
        static let seededCategories = "seededDefaultCategories"
        static let calendarPrefs = "calendarPreferences"
        static let calendarLog = "calendarSaveLog"
        static let suggestTimers = "suggestTimers"
        static let alarmOnTimeUp = "alarmOnTimeUp"
        static let pauseFromLockScreen = "pauseFromLockScreen"
        /// Written by pre-release builds; removed at launch (`removeRetiredKeys`).
        static let retired = ["plusUnlockedCache", "plusDeveloperUnlock", "plusDeveloperSwitchRevealed"]
    }

    /// Clears values earlier builds stored and nothing reads any more (a no-op once gone).
    static func removeRetiredKeys(_ defaults: UserDefaults) {
        for key in Keys.retired where defaults.object(forKey: key) != nil {
            defaults.removeObject(forKey: key)
        }
    }

    var context: ModelContext { container.mainContext }

    /// The Apple Watch link (nil on iPad, in tests and where WatchConnectivity isn't supported).
    @ObservationIgnored var watchLink: WatchLink?
    @ObservationIgnored var watchSaveObserver: (any NSObjectProtocol)?
    @ObservationIgnored private let widgetSnapshotURL: URL?
    @ObservationIgnored private var lastWidgetSnapshot: WidgetSnapshot?
    /// Widgets are only published once launch work (learning, archiving) is done.
    @ObservationIgnored private var isReady = false
    /// While a background rebuild of the learning history runs, incremental changes are
    /// journaled and replayed on top of its result, so none are lost.
    @ObservationIgnored private var rebuildsInFlight = 0
    @ObservationIgnored private var journal: [LearningChange] = []

    private enum LearningChange {
        case insert(SessionSample)
        case remove(UUID)
    }

    init(
        container: ModelContainer,
        controller: SessionController = SessionController(),
        storeInfo: StoreInfo = StoreInfo(),
        defaults: UserDefaults = .standard,
        learning: LearningService = LearningService(),
        widgetSnapshotURL: URL? = WidgetSnapshotStore.url,
        location: LocationService? = nil,
        schedulesSuggestions: Bool = true,
        liveActivitiesEnabled: Bool = true,
        alarmScheduler: (any AlarmScheduling)? = nil,
        loadHistoryInBackground: Bool = true,
        syncIdentity: SyncIdentity? = nil,
        launchArguments: [String] = ProcessInfo.processInfo.arguments
    ) {
        self.container = container
        self.controller = controller
        self.storeInfo = storeInfo
        self.defaults = defaults
        self.learning = learning
        self.widgetSnapshotURL = widgetSnapshotURL
        #if DEBUG
        self.location = location ?? LocationService(provider: SimulatedLocationProvider.fromLaunchArguments(launchArguments))
        #else
        self.location = location ?? LocationService()
        #endif
        explainers = ExplainerCenter(defaults: defaults)
        // Timer sync rides on iCloud sync: on only when the store mirrors to CloudKit (or
        // a test names this device).
        var syncsTimer = syncIdentity != nil
        if case .cloudKit = storeInfo.mode { syncsTimer = true }
        let timerSync = TimerSyncService(controller: controller, context: container.mainContext,
                                         identity: syncIdentity ?? SyncIdentity.current(defaults: defaults), isOn: syncsTimer)
        self.timerSync = timerSync
        Self.removeRetiredKeys(defaults)
        suggestions = SuggestionService(defaults: defaults, schedulesNotifications: schedulesSuggestions)
        let focus = FocusOverrides.load(defaults)
        focusOverrides = focus
        alarms = AlarmService(scheduler: alarmScheduler ?? AlarmKitScheduler(),
                              enabled: focus.alarmOn(setting: defaults.bool(forKey: Keys.alarmOnTimeUp)))
        // Automation: -skipIntro also keeps every one-off explainer away.
        explainers.suppressed = launchArguments.contains("-skipIntro")
        reviewPromptSuppressed = launchArguments.contains("-skipIntro")
        sync = Self.makeSyncMonitor(storeInfo.mode, defaults)
        autoSaveToCalendar = defaults.bool(forKey: Keys.autoSave)
        locationLearning = defaults.bool(forKey: Keys.location)
        chimeMinutes = defaults.integer(forKey: Keys.chime)
        hasSeenLocationExplainer = defaults.bool(forKey: Keys.locationExplainer)
        iCloudSyncEnabled = defaults.bool(forKey: Keys.iCloudSync)
        reviewPrompt = defaults.data(forKey: Keys.reviewPrompt).flatMap { try? JSONDecoder().decode(ReviewPrompt.self, from: $0) } ?? ReviewPrompt()
        hasSeenIntro = defaults.bool(forKey: Keys.seenIntro)
        // Targets below 2 h (from before the 2–8 h range) become 2 h.
        let storedTarget = defaults.integer(forKey: Keys.dailyTarget)
        let target = DailyTarget.normalize(storedTarget)
        dailyTargetMinutes = target
        if target != storedTarget { defaults.set(target, forKey: Keys.dailyTarget) }
        suggestTimers = defaults.bool(forKey: Keys.suggestTimers)
        alarmOnTimeUp = defaults.bool(forKey: Keys.alarmOnTimeUp)
        pauseFromLockScreen = defaults.object(forKey: Keys.pauseFromLockScreen) as? Bool ?? true
        calendarPrefs = defaults.data(forKey: Keys.calendarPrefs).flatMap { try? JSONDecoder().decode(CalendarPreferences.self, from: $0) } ?? CalendarPreferences()
        calendarLog = defaults.data(forKey: Keys.calendarLog).flatMap { try? JSONDecoder().decode(CalendarSaveLog.self, from: $0) } ?? CalendarSaveLog()
        quickStarts = defaults.data(forKey: Keys.quickStarts).flatMap { try? JSONDecoder().decode(QuickStartList.self, from: $0) } ?? .defaults

        controller.chimeIntervalMinutes = chimeMinutes
        controller.chimeIntervalDidChange()
        notifications.alarmCovers = { [weak alarms] state, now in alarms?.covers(state, now: now) ?? false }
        alarms.onCoverageChanged = { [weak controller] in controller?.broadcast() }
        // First, so the observers below already know which device holds the timer. The
        // end notification, the alarm and the Live Activity exist on that device only.
        controller.addObserver(timerSync)
        let isHolding: () -> Bool = { [weak self] in self?.timerSync.isHolding ?? true }
        controller.addObserver(HeldOnlyObserver(notifications, isHolding: isHolding))
        controller.addObserver(HeldOnlyObserver(alarms, isHolding: isHolding))
        liveActivities.allowsLockControl = pauseFromLockScreen
        if liveActivitiesEnabled { controller.addObserver(HeldOnlyObserver(liveActivities, isHolding: isHolding)) }
        controller.addObserver(WidgetSessionObserver(model: self))
        controller.onEvent = { [weak self, weak controller] event in
            Haptics.play(for: event)
            guard event == .reachedZero || event == .quickStartElapsed else { return }
            // Let the Live Activity and widgets switch to their overtime look.
            controller?.broadcast()
            // Explained once, after the session: never mid-focus.
            if event == .reachedZero { self?.explainers.trigger(.overtime) }
        }
        notifications.shouldPresentSuggestion = { [weak self] id in
            self?.shouldPresentSuggestion(id) ?? false
        }
        notifications.onSuggestionResponse = { [weak self] id, action in
            self?.handleSuggestionResponse(patternID: id, action: action)
        }
        wireSync()

        seedDefaultCategoriesIfNeeded()
        seedDefaultPresetsIfNeeded()

        // A session finished but not archived (app killed mid-finish, or finished from a
        // widget while the app wasn't running): archive it now.
        if let s = controller.state, s.isFinished {
            _ = archive(s)
            controller.clearFinished()
        }
        // Replaced in one step (archived, then the new session written): if the app died
        // in between, the file still holds the old session, already in the log. Drop it.
        if let s = controller.state, !s.isFinished, record(id: s.id) != nil {
            controller.reset()
        }
        if controller.hasActiveSession {
            showFocus = true
            explainers.sessionStarted()
        }
        isReady = true
        if loadHistoryInBackground {
            // With sync on, rows may have arrived from other devices since last time.
            let dedupe = storeInfo.mode != .local
            Task { await refreshLearningInBackground(dedupeFirst: dedupe) }
        } else {
            refreshLearning()
        }
        if liveActivitiesEnabled {
            liveActivities.cleanUpStale(activeSessionID: controller.hasActiveSession && timerSync.isHolding ? controller.state?.id : nil)
        }
        controller.broadcast()

        if launchArguments.contains("-showIntro") {
            showIntro = true
        } else if !launchArguments.contains("-skipIntro") && !hasSeenIntro {
            showIntro = true
        }
        offerAlarmOnceAfterUpdate()
    }

    private static func makeSyncMonitor(_ mode: HoraStore.Mode, _ defaults: UserDefaults) -> SyncMonitor {
        guard case .cloudKit(let id) = mode else { return SyncMonitor(containerID: nil) }
        let monitor = SyncMonitor(containerID: id)
        // CloudKit set up without trapping: clear the crash-loop marker once it has either
        // reported an event or stayed alive for a while.
        monitor.onHealthy = { HoraStore.cloudAttemptSucceeded(defaults) }
        return monitor
    }

    /// Connects the sync monitor and timer sync to this model (again after a reopen).
    private func wireSync() {
        sync.onImport = { [weak self] in
            guard let self else { return }
            Task { await self.handleImportedChanges() }
        }
        timerSync.archive = { [weak self] in _ = self?.archive($0) }
        timerSync.isArchived = { [weak self] in self?.record(id: $0) != nil }
        timerSync.onNotices = { [weak self] in self?.timerEndedElsewhere($0) }
        timerSync.onSettings = { [weak self] in self?.applySyncedSettings($0) }
    }

    // MARK: Turning sync on without a restart

    /// Reopens the store with iCloud mirroring right away, so turning sync on needs no
    /// restart. The same file is opened again with CloudKit; the store used until now is
    /// kept open and idle (closing a store under live objects is what crashes). Turning
    /// sync *off* still waits for the next launch: a running CloudKit mirror can't be
    /// taken down safely.
    ///
    /// If iCloud can't start (no account, not entitled, …) nothing changes except that
    /// Settings now says why, exactly as it would after a restart.
    func turnOnSyncNow(open: () -> HoraStore.Setup = { HoraStore.open(syncRequested: true) },
                       monitor: ((HoraStore.Mode, UserDefaults) -> SyncMonitor)? = nil) {
        guard iCloudSyncEnabled, storeInfo.mode == .local else { return }
        try? context.save()
        // Same guard as at launch: if CloudKit kills the app while starting, the next
        // launch stays local and says so.
        _ = HoraStore.beginCloudAttempt(defaults)
        let setup = open()
        guard case .cloudKit = setup.mode else {
            HoraStore.cloudAttemptSucceeded(defaults)
            storeInfo = StoreInfo(mode: storeInfo.mode, problem: setup.problem, storeError: storeInfo.storeError, syncRequestedAtLaunch: true)
            return
        }
        retiredContainers.append(container)
        container = setup.container
        storeInfo = StoreInfo(setup, syncRequested: true)
        sync = (monitor ?? Self.makeSyncMonitor)(setup.mode, defaults)
        let old = timerSync
        timerSync = TimerSyncService(controller: controller, context: container.mainContext, identity: old.identity, isOn: true)
        wireSync()
        controller.replaceObserver(old, with: timerSync)
        storeGeneration += 1
        controller.broadcast()
        Task { await refreshLearningInBackground(dedupeFirst: true) }
    }

    /// The introduction asks whether timers should ring as alarms (1.1). People who saw the
    /// introduction before that get the same choice once, as the alarm card, if the alarm
    /// is off and they've never seen that card. Not mid-session (it waits for next launch).
    private func offerAlarmOnceAfterUpdate() {
        guard hasSeenIntro, !showIntro, !alarmOnTimeUp, alarms.isSupported, alarms.access != .denied,
              !explainers.seen.contains(.alarm), !controller.hasActiveSession else { return }
        explainers.trigger(.alarm)
    }

    // MARK: Sessions

    /// `focusDefaults`: fill in the active Focus filter's category (when none is given) and
    /// privacy. Off where the user already saw and chose them (New Timer). Does nothing while
    /// a session is active (see `start(_:replacing:)` to replace it).
    func startSession(label: String, minutes: Double?, hueIndex: Int, symbol: String, quickStart: Bool = false, isBreak: Bool = false,
                      categoryID: UUID? = nil, isPrivate: Bool = false, alarm: AlarmChoice = .default, preset: TimerPreset? = nil,
                      present: Bool = true, focusDefaults: Bool = true) {
        let request = StartRequest(label: label, minutes: minutes, hueIndex: hueIndex, symbol: symbol, quickStart: quickStart,
                                   isBreak: isBreak, categoryID: categoryID, isPrivate: isPrivate, alarm: alarm,
                                   presetID: preset?.id, focusDefaults: focusDefaults)
        start(request, preset: preset, present: present)
    }

    /// What starting `request` now would mean: start, replace a mis-tapped session silently,
    /// or ask (`ReplacePrompt`).
    func startDecision(for request: StartRequest) -> ReplaceDecision {
        StartReplacement.decide(current: controller.state, request: request, now: controller.timeSource.now())
    }

    /// Starts `request` from a tap in the app. Returns the question to ask if a session is
    /// active (the caller shows it, anchored to what was tapped, and then calls
    /// `start(_:replacing:)` with the answer); nil when it started.
    @discardableResult
    func requestStart(_ request: StartRequest, preset: TimerPreset? = nil) -> ReplacePrompt? {
        switch startDecision(for: request) {
        case .start:
            start(request, preset: preset)
        case .replaceSilently:
            start(request, replacing: .discard, preset: preset)
        case .ask(let prompt):
            return prompt
        }
        return nil
    }

    /// Starts `request` without anyone to ask (Siri, Shortcuts, widgets, controls, a routine
    /// suggestion's Start): an active session is saved as Finish would (or dropped if it was
    /// a mis-tap seconds ago). Returns what was finished, for the spoken result.
    @discardableResult
    func startUnattended(_ request: StartRequest, preset: TimerPreset? = nil, present: Bool = false) -> (finished: SessionState?, mode: ReplaceMode?) {
        let previous = controller.state.flatMap { $0.isFinished ? nil : $0 }
        let mode = StartReplacement.unattendedMode(current: previous, now: controller.timeSource.now())
        start(request, replacing: mode, preset: preset, present: present)
        return (previous, mode)
    }

    /// The one way a session starts. With an active session it does nothing unless
    /// `replacing` says how to leave it; then it's one transition: the old session is
    /// finished (archived in the same store save as the card's "last used" date, learned
    /// from incrementally, calendar auto-save; no summary) or discarded, and the new one
    /// replaces it in a single controller change, so the active-session file is written once
    /// and every observer (Live Activity, alarm, notification, widgets) reconciles once:
    /// the old Live Activity is ended and the new one requested in the same pass, and the
    /// old alarm is cancelled (even while ringing) and the new one scheduled by one drain.
    @discardableResult
    func start(_ request: StartRequest, replacing mode: ReplaceMode? = nil, preset: TimerPreset? = nil, present: Bool = true) -> Bool {
        let active = controller.hasActiveSession
        if active && mode == nil {
            if present { showFocus = true }
            return false
        }
        var categoryID = request.categoryID, isPrivate = request.isPrivate
        if request.focusDefaults {
            (categoryID, isPrivate) = focusOverrides.applied(categoryID: categoryID, isPrivate: isPrivate, isBreak: request.isBreak) { category(id: $0) != nil }
        }
        // A category sets the colour.
        let hue = categoryID.flatMap { category(id: $0)?.hueIndex } ?? request.hueIndex
        let card = preset ?? request.presetID.flatMap(self.preset(id:))
        card?.lastUsedAt = .now

        var finishedRecord: FocusSessionRecord?
        var finished: SessionState?
        if active, mode == .finish, var old = controller.state {
            old.finish(at: controller.timeSource.now())
            finished = old
            // Saves the card's date too: one store write. Widgets follow the controller
            // change below (one snapshot for both).
            finishedRecord = archive(old, publishWidgets: false)
        } else if card != nil {
            try? context.save()
        }
        guard controller.start(label: request.label, plannedMinutes: request.minutes, hueIndex: hue, symbol: request.symbol,
                               isQuickStart: request.quickStart, isBreak: request.isBreak, categoryID: categoryID,
                               isPrivate: isPrivate, alarm: request.alarm, replacing: active) != nil else { return false }
        if active {
            // Straight into the new session: no summary, no cards queued for "after".
            summary = nil
        }
        if present {
            Haptics.start()
            showFocus = true
        }
        explainers.sessionStarted()
        refreshSuggestions()

        // Notifications are asked for in context, with a one-off card, never by surprise.
        let isBreak = request.isBreak
        Task {
            await notifications.refreshStatus()
            if notifications.authorization == .notDetermined && !isBreak {
                explainers.trigger(.notifications)
            }
            controller.broadcast()
        }
        if locationLearning && !isBreak { Task { await tagPlaceForActiveSession() } }
        if let finishedRecord, let finished, !finished.isBreakSession, autoSaveToCalendar {
            Task { await saveToDefaultCalendar(finishedRecord) }
        }
        return true
    }

    private func preset(id: UUID) -> TimerPreset? {
        var d = FetchDescriptor<TimerPreset>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    func startQuick(_ entry: QuickStartEntry, present: Bool = true) {
        startSession(label: entry.label, minutes: entry.minutes.map(Double.init), hueIndex: entry.hueIndex, symbol: entry.symbol,
                     categoryID: entry.categoryID, present: present)
    }

    func startJustFive(present: Bool = true) {
        start(.justFive, present: present)
    }

    /// A short break, logged separately and never counted as focus.
    func startBreak(minutes: Double = 5) {
        summary = nil
        startSession(label: "Break", minutes: minutes, hueIndex: 6, symbol: "cup.and.saucer", isBreak: true)
    }

    func finishActiveSession(present: Bool = true) {
        guard let finished = controller.finish(), finished.isFinished else { return }
        let record = archive(finished)
        controller.clearFinished()
        refreshSuggestions()
        showFocus = false
        if present { Haptics.finish() }
        explainers.sessionEnded()
        if finished.isBreakSession {
            banner = "Break logged"
            return
        }
        reviewPrompt.sessionFinished(focused: finished.focused(at: finished.finishedAt ?? finished.lastEventDate), isBreak: false)
        summary = SummaryRoute(id: record.id, justFinished: true)
        if present {
            explainers.trigger(.summary)
            if liveActivities.areEnabled { explainers.trigger(.liveActivity) }
        }
        if autoSaveToCalendar {
            Task { await saveToDefaultCalendar(record) }
        }
    }

    @discardableResult
    func archive(_ state: SessionState, publishWidgets: Bool = true) -> FocusSessionRecord {
        if let existing = record(id: state.id) { return existing }
        let record = FocusSessionRecord(state: state)
        if let id = state.categoryID, let c = category(id: id) {
            record.categoryName = c.name
            record.categoryHue = c.hueIndex
        }
        context.insert(record)
        try? context.save()
        if !record.isBreak { learnInsert(record.sample) }
        if publishWidgets { publishWidgetSnapshot() }
        return record
    }

    func record(id: UUID) -> FocusSessionRecord? {
        try? context.fetch(FocusSessionRecord.byID(id)).first
    }

    /// Rewrites a stored session's timeline (e.g. a pause reason added later) and keeps the
    /// derived fields and the learner in step.
    func update(_ record: FocusSessionRecord, with state: SessionState) {
        let hue = record.hueIndex, symbol = record.symbol
        record.apply(state)
        record.hueIndex = hue
        record.symbol = symbol
        try? context.save()
        if !record.isBreak {
            learnRemove(record.id)
            learnInsert(record.sample)
        }
    }

    /// Deletes a session from the log for good. Learning, insights, today's total and the
    /// widgets update incrementally (one sample out); a calendar event already written is
    /// left alone.
    func delete(_ record: FocusSessionRecord) {
        let id = record.id
        let wasFocus = !record.isBreak
        context.delete(record)
        try? context.save()
        if wasFocus { learnRemove(id) }
        if summary?.id == id { summary = nil }
        publishWidgetSnapshot()
        refreshSuggestions()
    }

    /// "Remove from Recents": hides this label from the Recent list (every earlier session
    /// with the same label key, since Recents shows one row per label). The sessions stay in
    /// the log, Insights and learning; a new session with that label shows up again.
    func hideFromRecents(_ record: FocusSessionRecord) {
        let key = record.labelKey
        let until = record.finishedAt
        let d = FetchDescriptor<FocusSessionRecord>(predicate: #Predicate { $0.labelKey == key && !$0.hiddenFromRecents && $0.finishedAt <= until })
        for r in (try? context.fetch(d)) ?? [] { r.hiddenFromRecents = true }
        record.hiddenFromRecents = true
        try? context.save()
    }

    // MARK: Private sessions

    /// Makes the running session private (or not). Live Activity, widgets and the end
    /// notification follow at once.
    func setActiveSessionPrivate(_ on: Bool) {
        controller.setPrivate(on)
        if on { explainers.trigger(.privateTimers) }
    }

    /// Re-files a finished session as private (or not): its calendar title is not rewritten.
    func setPrivate(_ on: Bool, for record: FocusSessionRecord) {
        guard var s = record.state else { return }
        s.isPrivate = on ? true : nil
        update(record, with: s)
    }

    // MARK: Suggestions

    /// When the running session will likely be over: suggestions don't fire before then.
    private var busyUntil: Date? {
        guard let s = controller.state, !s.isFinished else { return nil }
        let now = controller.timeSource.now()
        if let r = s.remaining(at: now) { return now.addingTimeInterval(max(0, r) + 15 * 60) }
        return now.addingTimeInterval(2 * 3600)
    }

    /// Replaces the scheduled suggestions if anything relevant changed. Cheap: reads only
    /// the last few weeks of the in-memory history, and is a no-op when nothing changed.
    func refreshSuggestions() {
        guard isReady, learning.isLoaded else { return }
        suggestions.refresh(enabled: effectiveSuggestionsOn && notifications.authorization != .denied,
                            history: learning.history, revision: learning.revision,
                            now: controller.timeSource.now(), busyUntil: busyUntil)
    }

    /// A per-timer or per-session alarm choice waiting for the card's "Turn on the alarm".
    @ObservationIgnored private var pendingAlarmChoice: (() -> Void)?

    /// Choosing a timer's or the running session's alarm. On, when Hora has never been
    /// allowed to set alarms, goes through the alarm card first (its button asks, from the
    /// foreground; never from the background); `apply` runs after the answer, also when
    /// denied (the choice stays and "Alarms are off for Hora" says why it won't ring).
    /// Default and Off apply at once.
    func requestAlarmChoice(_ choice: AlarmChoice, apply: @escaping () -> Void) {
        guard choice == .on, alarms.access == .notDetermined else {
            apply()
            return
        }
        pendingAlarmChoice = apply
        explainers.replay(.alarm)
    }

    /// Whether the running session will ring at zero (its choice, the Focus filter, the
    /// setting, and permission).
    func alarmRings(for state: SessionState) -> Bool {
        alarms.access == .authorized && AlarmPlanner.isOn(for: state, enabled: effectiveAlarmOn)
    }

    /// The bell in Focus: flips this session's alarm (explicitly On or Off).
    func toggleAlarmForActiveSession() {
        guard let s = controller.state, !s.isFinished else { return }
        let choice: AlarmChoice = alarmRings(for: s) ? .off : .on
        requestAlarmChoice(choice) { [weak self] in self?.controller.setAlarm(choice) }
    }

    /// Closes the explainer on screen ("Not now" or ×); a choice waiting for it is dropped.
    func dismissExplainer() {
        pendingAlarmChoice = nil
        explainers.dismiss()
    }

    /// Turning the alarm on goes through its card (which asks for AlarmKit permission).
    func requestAlarmOnTimeUp(_ on: Bool) {
        pendingAlarmChoice = nil
        if on {
            explainers.replay(.alarm)
        } else {
            alarmOnTimeUp = false
        }
    }

    /// Turning suggestions on goes through their card (which asks for notifications).
    func requestSuggestTimers(_ on: Bool) {
        if on {
            explainers.replay(.suggestions)
        } else {
            suggestTimers = false
        }
    }

    private func shouldPresentSuggestion(_ patternID: String) -> Bool {
        guard effectiveSuggestionsOn, !controller.hasActiveSession else { return false }
        guard let p = suggestions.pattern(id: patternID) else { return true }
        let today = Calendar.current.startOfDay(for: .now)
        return !learning.history.reversed().prefix { $0.start >= today }.contains { $0.labelKey == p.labelKey }
    }

    func handleSuggestionResponse(patternID: String, action: String) {
        switch action {
        case SuggestionService.notTodayAction, UNNotificationDismissActionIdentifier:
            suggestions.dismissed(patternID)
            refreshSuggestions()
        case SuggestionService.startAction, UNNotificationDefaultActionIdentifier:
            if suggestions.pattern(id: patternID) == nil {
                suggestions.invalidate()
                refreshSuggestions()
            }
            guard let p = suggestions.pattern(id: patternID) else { return }
            suggestions.accepted(patternID)
            guard action == SuggestionService.startAction else { return }
            startSuggested(p)
        default:
            break
        }
    }

    /// Starts a suggested routine like its most recent session (colour, symbol, category,
    /// privacy), for its usual length; its alarm follows the card with the same name, if
    /// there is one. Answered from a notification, so nobody is asked: a session still
    /// running is saved as Finish would.
    func startSuggested(_ p: RoutinePattern) {
        let key = p.labelKey
        var d = FetchDescriptor<FocusSessionRecord>(predicate: #Predicate { $0.labelKey == key && !$0.isBreak },
                                                    sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 1
        let last = try? context.fetch(d).first
        let card = (try? context.fetch(FetchDescriptor<TimerPreset>()))?.first { LabelNormalizer.normalize($0.label) == key }
        let request = StartRequest(label: last?.label ?? p.label, minutes: p.usualMinutes.map(Double.init), hueIndex: last?.hueIndex ?? 3,
                                   symbol: last?.symbol ?? "timer", categoryID: last?.categoryID, isPrivate: last?.isPrivate ?? p.isPrivate,
                                   alarm: card?.alarmChoice ?? .default)
        startUnattended(request, present: true)
    }

    private func learnInsert(_ sample: SessionSample) {
        learning.insert(sample)
        if rebuildsInFlight > 0 { journal.append(.insert(sample)) }
    }

    private func learnRemove(_ id: UUID) {
        learning.remove(id: id)
        if rebuildsInFlight > 0 { journal.append(.remove(id)) }
    }

    /// Full rebuild from the store, on the main actor. Reads the scalar projection only,
    /// never the session timelines.
    func refreshLearning() {
        let samples = (try? context.fetch(FocusSessionRecord.sampleProjection))?.map(\.sample) ?? []
        learning.replaceAll(samples)
        publishWidgetSnapshot()
    }

    /// Full rebuild with the fetch on a background context (launch, sync import, bulk
    /// changes), so years of history never block the main thread.
    func refreshLearningInBackground(dedupeFirst: Bool = false) async {
        rebuildsInFlight += 1
        let container = self.container
        let samples = await Task.detached(priority: .userInitiated) {
            let ctx = ModelContext(container)
            if dedupeFirst { _ = try? StoreMaintenance.dedupe(ctx) }
            return ((try? ctx.fetch(FocusSessionRecord.sampleProjection)) ?? []).map(\.sample)
        }.value
        learning.replaceAll(samples)
        for change in journal {
            switch change {
            case .insert(let s): learning.insert(s)
            case .remove(let id): learning.remove(id: id)
            }
        }
        rebuildsInFlight -= 1
        if rebuildsInFlight == 0 { journal.removeAll() }
        publishWidgetSnapshot()
        refreshSuggestions()
    }

    /// Synced changes arrived: merge duplicates, then rebuild what depends on history.
    func handleImportedChanges() async {
        syncTimer()
        await refreshLearningInBackground(dedupeFirst: true)
    }

    // MARK: Timer sync

    /// Merges what other devices say about the running timer (and the synced settings).
    func syncTimer() {
        let wasActive = controller.hasActiveSession
        timerSync.pull()
        guard wasActive != controller.hasActiveSession else { return }
        if !controller.hasActiveSession {
            showFocus = false
            explainers.sessionEnded()
        } else {
            // A timer started on another device just appeared here.
            explainers.sessionStarted()
            explainers.trigger(.timerSync)
        }
        refreshSuggestions()
    }

    /// Brings the Live Activity and the alarm to this device ("Continue here", Handoff).
    func continueTimerHere() {
        timerSync.continueHere()
    }

    /// Tells the person why their timer is gone: an alert in the app, and a notification
    /// too when Hora isn't on screen (public wording there: a private timer stays private).
    private func timerEndedElsewhere(_ notices: [TimerEndNotice]) {
        guard let notice = notices.last else { return }
        endNotice = notice
        summary = nil
        let kind = timerSync.identity.kind
        if UIApplication.shared.applicationState != .active {
            notifications.postTimerEnded(id: notice.id, body: notice.message(ownKind: kind, public: true))
        }
    }

    /// What the alert says (in the app, so a private timer shows its name).
    func endNoticeMessage(_ notice: TimerEndNotice) -> String {
        notice.message(ownKind: timerSync.identity.kind)
    }

    func dismissEndNotice() {
        if let notice = endNotice { notifications.removeTimerEnded(id: notice.id) }
        endNotice = nil
    }

    /// Another device changed Quick starts or the daily target.
    private func applySyncedSettings(_ synced: SyncedSettings) {
        if let list = synced.quickStarts?.value, list != quickStarts { quickStarts = list }
        if let target = synced.dailyTarget?.value {
            let minutes = DailyTarget.normalize(target)
            if minutes != dailyTargetMinutes { dailyTargetMinutes = minutes }
        }
    }

    // MARK: Explainers

    func performExplainerAction(_ explainer: Explainer) {
        explainers.dismiss()
        switch explainer.action {
        case .allowNotifications:
            Task {
                await notifications.requestAuthorizationIfNeeded()
                controller.broadcast()
            }
        case .enableLocation:
            hasSeenLocationExplainer = true
            if location.access == .denied || location.access == .restricted {
                banner = "Location is off for Hora in iOS Settings"
                return
            }
            Task {
                locationLearning = await location.requestPermission()
                if location.access == .approximateOnly { banner = "Turn on Precise Location for Hora to learn places" }
                if locationLearning, controller.hasActiveSession { await tagPlaceForActiveSession() }
            }
        case .enableICloud:
            iCloudSyncEnabled = true
            turnOnSyncNow()
        case .enableSuggestions:
            Task {
                await notifications.requestAuthorizationIfNeeded()
                if notifications.authorization == .denied {
                    banner = "Notifications are off for Hora in iOS Settings"
                    suggestTimers = false
                } else {
                    suggestTimers = true
                }
            }
        case .enableAlarm:
            if let apply = pendingAlarmChoice {
                // Asked for one timer or session: permission only, the setting stays as is.
                pendingAlarmChoice = nil
                Task {
                    let access = await alarms.requestAccess()
                    if access == .unsupported {
                        banner = "Alarms aren't available on this device"
                    } else {
                        apply()
                    }
                    controller.broadcast()
                }
                return
            }
            Task {
                switch await alarms.requestAccess() {
                case .authorized:
                    alarmOnTimeUp = true
                case .denied:
                    // Stays on: Settings shows it's off in iOS Settings, and it starts working
                    // as soon as it's allowed there.
                    alarmOnTimeUp = true
                case .unsupported:
                    alarmOnTimeUp = false
                    banner = "Alarms aren't available on this device"
                case .notDetermined:
                    break
                }
            }
        case .allowCalendarList:
            let then = pendingCalendarChoice
            pendingCalendarChoice = nil
            Task {
                if await calendar.requestFullAccess() {
                    then?()
                } else {
                    banner = "Calendar list is off for Hora in iOS Settings"
                }
            }
        case nil:
            break
        }
    }

    // MARK: Calendar

    func saveToDefaultCalendar(_ record: FocusSessionRecord) async {
        guard !record.savedToCalendar, !record.isBreak, let state = record.state else { return }
        // Per-category choice: e.g. log Work but not Free time.
        if let id = record.categoryID, let c = category(id: id), !c.autoSavesToCalendar { return }
        let resolution = resolveCalendar(categoryID: record.categoryID)
        do {
            let saved = try await calendar.save(state, category: record.categoryName, into: resolution.calendar)
            markSaved(record, identifier: saved.identifier, calendarTitle: saved.calendarTitle)
            if let missing = resolution.unavailable {
                banner = "Saved to \(saved.calendarTitle) (\(missing.title) isn't available)"
            } else {
                banner = "Saved to \(saved.calendarTitle)"
            }
        } catch {
            banner = error.localizedDescription
        }
    }

    func markSaved(_ record: FocusSessionRecord, identifier: String?, calendarTitle: String? = nil) {
        record.savedToCalendar = true
        record.calendarEventIdentifier = identifier
        try? context.save()
        if let calendarTitle, !calendarTitle.isEmpty {
            calendarLog.record(calendarTitle, for: record.id)
        }
    }

    // MARK: Calendar choice

    /// Category override → default setting → system default, checked against what exists now.
    func resolveCalendar(categoryID: UUID?) -> CalendarPreferences.Resolution {
        calendarPrefs.resolve(categoryID: categoryID) { calendar.isUsable($0) }
    }

    /// Runs `then` once Hora may list calendars. Without that permission the one-off card
    /// explains why it's needed first; nothing is asked for until its button is tapped.
    func chooseCalendar(then: @escaping () -> Void) {
        if calendar.canListCalendars {
            then()
        } else {
            pendingCalendarChoice = then
            explainers.replay(.calendarChoice)
        }
    }

    /// Calendar the session summary should mention, if it was saved.
    func savedCalendarTitle(for record: FocusSessionRecord) -> String? {
        calendarLog.title(for: record.id)
    }

    // MARK: Categories

    func category(id: UUID) -> Category? {
        var d = FetchDescriptor<Category>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    @discardableResult
    func createCategory(name: String, hueIndex: Int, symbol: String = "circle.fill") -> Category {
        let order = ((try? context.fetch(FetchDescriptor<Category>()))?.map(\.sortOrder).max() ?? -1) + 1
        let c = Category(name: name.trimmingCharacters(in: .whitespacesAndNewlines), hueIndex: hueIndex, symbol: symbol, sortOrder: order)
        context.insert(c)
        try? context.save()
        return c
    }

    /// Deletes the category only. Sessions keep their copy of its name and colour; cards
    /// and quick starts become uncategorised.
    func deleteCategory(_ c: Category) {
        let id = c.id
        for p in (try? context.fetch(FetchDescriptor<TimerPreset>(predicate: #Predicate { $0.categoryID == id }))) ?? [] { p.categoryID = nil }
        quickStarts.detachCategory(id)
        calendarPrefs.removeCategory(id)
        context.delete(c)
        try? context.save()
    }

    /// Files the running session under a category (its colour follows).
    func setCategoryForActiveSession(_ c: Category?) {
        controller.setCategory(c?.id, hueIndex: c?.hueIndex)
    }

    /// Re-files a finished session. Its colour follows the category.
    func setCategory(_ c: Category?, for record: FocusSessionRecord) {
        guard var s = record.state else { return }
        s.categoryID = c?.id
        if let c { s.hueIndex = c.hueIndex }
        update(record, with: s)
        record.hueIndex = s.hueIndex
        record.categoryName = c?.name ?? ""
        record.categoryHue = c?.hueIndex
        try? context.save()
    }

    func seedDefaultCategoriesIfNeeded() {
        guard !defaults.bool(forKey: Keys.seededCategories) else { return }
        defaults.set(true, forKey: Keys.seededCategories)
        guard ((try? context.fetchCount(FetchDescriptor<Category>())) ?? 0) == 0 else { return }
        Category.insertStarters(into: context)
        try? context.save()
    }

    // MARK: Places

    /// Takes one reading and files the active session under the place it was taken at
    /// (a named place wins over an unnamed one nearby), or a new unnamed place. Readings too
    /// uncertain to tell places apart are dropped rather than creating a stray place.
    func tagPlaceForActiveSession() async {
        guard locationLearning, location.isAuthorized, let sessionID = controller.state?.id else { return }
        guard case .success(let fix) = await location.reading(askIfNeeded: false) else { return }
        guard controller.state?.id == sessionID, controller.state?.isFinished == false else { return }
        let places = allPlaces()
        switch PlaceClusterer.assign(latitude: fix.latitude, longitude: fix.longitude, to: places.map(\.point)) {
        case .existing(let updated):
            if let place = places.first(where: { $0.id == updated.id }) {
                place.latitude = updated.latitude
                place.longitude = updated.longitude
                place.visitCount = updated.visits
                controller.setPlace(place.id)
            }
        case .new:
            let place = Place(latitude: fix.latitude, longitude: fix.longitude)
            context.insert(place)
            controller.setPlace(place.id)
        }
        try? context.save()
    }

    /// Where the device is now, for Places: one reading, matched to the user's places.
    enum HereResult: Equatable {
        case found(LocationFix, placeID: UUID?)
        case problem(LocationProblem)
    }

    func locateHere(askIfNeeded: Bool) async -> HereResult {
        switch await location.reading(askIfNeeded: askIfNeeded) {
        case .failure(let problem):
            return .problem(problem)
        case .success(let fix):
            let match = PlaceClusterer.match(latitude: fix.latitude, longitude: fix.longitude, in: allPlaces().map(\.point))
            return .found(fix, placeID: match?.id)
        }
    }

    /// Saves where the device is as a named place. If the reading is already within one of
    /// the user's places, that place is renamed instead (no duplicates). Unnamed places
    /// learned at the same spot fold into it, and place learning turns on, since that's what
    /// files later sessions under it.
    @discardableResult
    func addPlace(named name: String, at fix: LocationFix) -> Place {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let places = allPlaces()
        let place: Place
        if let match = PlaceClusterer.match(latitude: fix.latitude, longitude: fix.longitude, in: places.map(\.point)),
           let existing = places.first(where: { $0.id == match.id }) {
            place = existing
        } else {
            place = Place(latitude: fix.latitude, longitude: fix.longitude)
            place.visitCount = 0
            context.insert(place)
        }
        if !trimmed.isEmpty { place.name = trimmed }
        mergeUnnamedPlaces(into: place)
        locationLearning = true
        try? context.save()
        refreshLearning()
        return place
    }

    func renamePlace(_ place: Place, to name: String) {
        place.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !place.name.isEmpty { mergeUnnamedPlaces(into: place) }
        try? context.save()
        refreshLearning()
    }

    /// Deletes one place. Its sessions stay, without a place.
    func deletePlace(_ place: Place) {
        detachSessions(from: place.id, to: nil)
        context.delete(place)
        try? context.save()
        refreshLearning()
    }

    /// Finished focus sessions per place (breaks not counted), from the in-memory history.
    func sessionCountsByPlace() -> [UUID: Int] {
        learning.aggregate().byPlace.mapValues(\.sessions)
    }

    private func allPlaces() -> [Place] {
        (try? context.fetch(FetchDescriptor<Place>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    /// Folds unnamed places at the same spot into `target`: their sessions move over and
    /// their visits add up.
    private func mergeUnnamedPlaces(into target: Place) {
        let places = allPlaces()
        for point in PlaceClusterer.mergeable(into: target.point, from: places.map(\.point)) {
            guard let other = places.first(where: { $0.id == point.id }) else { continue }
            detachSessions(from: other.id, to: target.id)
            target.visitCount += other.visitCount
            context.delete(other)
        }
    }

    private func detachSessions(from id: UUID, to newID: UUID?) {
        let records = (try? context.fetch(FetchDescriptor<FocusSessionRecord>(predicate: #Predicate { $0.placeID == id }))) ?? []
        for r in records { r.setPlace(newID) }
        if controller.state?.placeID == id { controller.setPlace(newID) }
    }

    /// Best guess of where the user is right now without taking a new fix: the place of a
    /// session that ended in the last three hours.
    var recentPlaceID: UUID? {
        guard locationLearning else { return nil }
        if let id = controller.state?.placeID { return id }
        var d = FetchDescriptor<FocusSessionRecord>(sortBy: [SortDescriptor(\.finishedAt, order: .reverse)])
        d.fetchLimit = 1
        guard let last = try? context.fetch(d).first, Date.now.timeIntervalSince(last.finishedAt) < 3 * 3600 else { return nil }
        return last.placeID
    }

    func placeName(_ id: UUID?) -> String? {
        guard let id else { return nil }
        var d = FetchDescriptor<Place>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return (try? context.fetch(d).first)?.displayName
    }

    func deleteAllPlaces() {
        for place in (try? context.fetch(FetchDescriptor<Place>())) ?? [] { context.delete(place) }
        let records = (try? context.fetch(FetchDescriptor<FocusSessionRecord>(predicate: #Predicate { $0.placeID != nil }))) ?? []
        for r in records { r.setPlace(nil) }
        controller.setPlace(nil)
        try? context.save()
        refreshLearning()
    }

    // MARK: Data management

    /// Deletes object by object (not a batch delete) so that, with sync on, the deletions are
    /// mirrored to iCloud as well.
    func deleteAllData() {
        controller.reset()
        timerSync.eraseRows()
        for r in (try? context.fetch(FetchDescriptor<FocusSessionRecord>())) ?? [] { context.delete(r) }
        for p in (try? context.fetch(FetchDescriptor<Place>())) ?? [] { context.delete(p) }
        for p in (try? context.fetch(FetchDescriptor<TimerPreset>())) ?? [] { context.delete(p) }
        for c in (try? context.fetch(FetchDescriptor<Category>())) ?? [] { context.delete(c) }
        try? context.save()
        defaults.set(false, forKey: Keys.seededPresets)
        defaults.set(false, forKey: Keys.seededCategories)
        quickStarts = .defaults
        seedDefaultCategoriesIfNeeded()
        seedDefaultPresetsIfNeeded()
        showFocus = false
        refreshLearning()
    }

    func exportHistory() throws -> URL {
        let records = (try? context.fetch(FetchDescriptor<FocusSessionRecord>(sortBy: [SortDescriptor(\.startedAt)]))) ?? []
        let places = (try? context.fetch(FetchDescriptor<Place>())) ?? []
        let export = HistoryExport(
            exportedAt: .now,
            app: "Hora",
            sessions: records.compactMap { r in
                r.state.map { HistoryExport.Session(state: $0, savedToCalendar: r.savedToCalendar) }
            },
            places: places.map { HistoryExport.PlaceInfo(id: $0.id, name: $0.name, latitude: $0.latitude, longitude: $0.longitude, visits: $0.visitCount) }
        )
        let encoder = JSONEncoder.hora
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(export)
        let stamp = Date.now.formatted(.iso8601.year().month().day())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Hora-history-\(stamp).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Seeds the built-in cards once per device, with fixed IDs so devices that sync don't
    /// end up with two of each.
    func seedDefaultPresetsIfNeeded() {
        guard !defaults.bool(forKey: Keys.seededPresets) else { return }
        defaults.set(true, forKey: Keys.seededPresets)
        let existing = (try? context.fetchCount(FetchDescriptor<TimerPreset>())) ?? 0
        guard existing == 0 else { return }
        let base = Date(timeIntervalSinceReferenceDate: 0)
        for (i, p) in TimerPreset.builtIns.enumerated() {
            let preset = TimerPreset(id: p.id, label: p.label, minutes: p.minutes, hueIndex: p.hue, symbol: p.symbol,
                                     createdAt: base.addingTimeInterval(Double(i)))
            preset.categoryID = Category.starterID(forHue: p.hue)
            context.insert(preset)
        }
        try? context.save()
    }

    // MARK: Today & widgets

    /// Focus today (finished sessions; breaks excluded).
    var todayFocusSeconds: Double {
        learning.aggregate().todaySeconds
    }

    /// Rewrites the widgets' snapshot if anything they show changed, and only then asks
    /// WidgetKit to reload.
    func publishWidgetSnapshot() {
        guard isReady else { return }
        let aggregate = learning.aggregate()
        var active: WidgetSnapshot.Active?
        if let s = controller.state, !s.isFinished {
            active = WidgetSnapshot.Active(hueIndex: s.hueIndex, symbol: s.publicSymbol, state: FocusActivityState.make(from: s, now: controller.timeSource.now()))
        }
        let snapshot = WidgetSnapshot(
            day: aggregate.day,
            todayFocusSeconds: aggregate.todaySeconds.rounded(),
            streakDays: aggregate.insights.currentStreakDays,
            dailyTargetMinutes: dailyTargetMinutes,
            active: active,
            quickStarts: quickStarts.entries
        )
        guard snapshot != lastWidgetSnapshot else { return }
        lastWidgetSnapshot = snapshot
        guard let widgetSnapshotURL else { return }
        if WidgetSnapshotStore.save(snapshot, to: widgetSnapshotURL) {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Called when the app comes back: day may have rolled over, files may have changed.
    func sceneDidBecomeActive() {
        controller.restore()
        if let s = controller.state, s.isFinished {
            let record = archive(s)
            controller.clearFinished()
            explainers.sessionEnded()
            if !s.isBreakSession { summary = SummaryRoute(id: record.id, justFinished: true) }
        }
        syncTimer()
        controller.broadcast()
        publishWidgetSnapshot()
        watchLink?.listsMayHaveChanged()
        sync.refreshAccount()
        // Alarm permission may have changed in iOS Settings.
        let alarmAccess = alarms.access
        alarms.refreshAccess()
        if alarms.access != alarmAccess { controller.broadcast() }
        Task {
            await notifications.refreshStatus()
            refreshSuggestions()
        }
        Task { await refreshFocusFilter() }
    }

    /// Re-reads the active Focus filter from the system, so a missed `perform()` (e.g. the
    /// Focus ended while Hora couldn't run) never leaves stale overrides behind.
    func refreshFocusFilter() async {
        guard readsSystemFocusFilter, !focusFilterPinned else { return }
        // Nil: couldn't tell, so keep what the last perform() said.
        guard let active = await HoraFocusFilter.active(), !focusFilterPinned else { return }
        focusOverrides = active
    }

    func sceneDidEnterBackground() {
        controller.flushPersistence()
    }
}

/// Keeps the widget snapshot in step with the active session.
private final class WidgetSessionObserver: SessionObserver {
    weak var model: AppModel?
    init(model: AppModel) { self.model = model }
    func sessionDidChange(_ state: SessionState?, now: Date) {
        model?.publishWidgetSnapshot()
    }
}

// MARK: - App Intents

extension AppModel: SessionCommandHandling {
    /// Starts a timer. A session already running is saved as Finish would and replaced
    /// (Siri, Shortcuts, widgets and controls can't ask), and the reply says so.
    func commandStart(label: String, minutes: Double?, quickStart: Bool) throws -> String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = quickStart ? StartRequest.justFive : StartRequest(label: trimmed, minutes: minutes, hueIndex: 3, symbol: "timer")
        let (finished, mode) = startUnattended(request)
        if let replaced = StartReplacement.replacedResult(finished: finished, mode: mode, started: request) { return replaced }
        if quickStart { return "Five minutes, starting now." }
        let what = request.isPrivate || trimmed.isEmpty ? "" : " on \(trimmed)"
        return minutes.map { "Focusing\(what) for \(Int($0)) minutes." } ?? "Focusing\(what)."
    }

    func commandStartQuick(_ entry: QuickStartEntry) throws -> String {
        let request = StartRequest(label: entry.label, minutes: entry.minutes.map(Double.init), hueIndex: entry.hueIndex,
                                   symbol: entry.symbol, categoryID: entry.categoryID)
        let (finished, mode) = startUnattended(request)
        return StartReplacement.replacedResult(finished: finished, mode: mode, started: request) ?? "Started \(entry.title)."
    }

    /// Starts a timer card (the Apple Watch's list): as the card's tap does, but without
    /// asking (the watch already confirmed), so a running session is finished first.
    func commandStartCard(_ id: UUID) throws -> String {
        guard let card = preset(id: id) else { throw SessionCommandError.unknownTimer }
        let request = StartRequest(card: card)
        let (finished, mode) = startUnattended(request, preset: card)
        return StartReplacement.replacedResult(finished: finished, mode: mode, started: request) ?? "Started “\(request.publicLabel)”."
    }

    func commandTogglePause() throws -> String {
        guard controller.hasActiveSession else { throw SessionCommandError.noActiveSession }
        controller.togglePause()
        return controller.state?.isRunning == true ? "Resumed." : "Paused."
    }

    func commandSplit() throws -> String {
        guard controller.hasActiveSession else { throw SessionCommandError.noActiveSession }
        controller.split()
        return "Started part \(controller.state?.subtasks.count ?? 2)."
    }

    func commandFinish() throws -> String {
        guard let s = controller.state, !s.isFinished else { throw SessionCommandError.noActiveSession }
        let focused = s.focused(at: controller.timeSource.now())
        finishActiveSession(present: false)
        return s.isBreakSession ? "Break logged." : "Finished. You focused for \(Format.human(focused))."
    }

    func commandParkThought(_ text: String) throws -> String {
        guard controller.hasActiveSession else { throw SessionCommandError.noActiveSession }
        controller.addNote(text)
        return "Parked. It'll be waiting when you finish."
    }

    func commandSettle() async {
        controller.flushPersistence()
        await liveActivities.settle()
        await alarms.settle()
    }
}

// MARK: - Focus filter

extension AppModel: FocusFilterHandling {
    func applyFocusFilter(_ overrides: FocusOverrides) {
        // A simulated filter (debug launch argument) isn't replaced by the real one.
        guard !focusFilterPinned else { return }
        focusOverrides = overrides
    }

    func focusFilterCategories() -> [CategoryEntity] {
        let d = FetchDescriptor<Category>(predicate: #Predicate { !$0.isArchived }, sortBy: [SortDescriptor(\.sortOrder)])
        return ((try? context.fetch(d)) ?? []).map { CategoryEntity(id: $0.id, name: $0.name, symbol: $0.symbol) }
    }
}

nonisolated struct HistoryExport: Codable {
    struct Session: Codable {
        var state: SessionState
        var savedToCalendar: Bool
    }
    struct PlaceInfo: Codable {
        var id: UUID
        var name: String
        var latitude: Double
        var longitude: Double
        var visits: Int
    }
    var exportedAt: Date
    var app: String
    var sessions: [Session]
    var places: [PlaceInfo]
}

enum Haptics {
    static func play(for event: SessionEvent) {
        switch event {
        case .reachedZero, .quickStartElapsed:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .intervalChime:
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
        }
    }

    static func start() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func finish() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}
