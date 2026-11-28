import SwiftData
import SwiftUI
import UIKit

@main
struct HoraApp: App {
    @State private var model: AppModel
    @State private var typing = TextEntryMonitor()

    init() {
        #if DEBUG
        // -syncOn: as if sync had been turned on before this launch (to see its states).
        if ProcessInfo.processInfo.arguments.contains("-syncOn") {
            UserDefaults.standard.set(true, forKey: AppModel.Keys.iCloudSync)
        }
        #endif
        let defaults = UserDefaults.standard
        var syncRequested = defaults.bool(forKey: AppModel.Keys.iCloudSync)
        var crashed = false
        if syncRequested && !HoraStore.beginCloudAttempt(defaults) {
            // The last launch died while starting CloudKit: stay local and say so.
            crashed = true
            syncRequested = false
            defaults.set(false, forKey: AppModel.Keys.iCloudSync)
            HoraStore.cloudAttemptSucceeded(defaults)
        } else if !syncRequested {
            HoraStore.cloudAttemptSucceeded(defaults)
        }
        let setup = HoraStore.open(syncRequested: syncRequested)
        if setup.mode == .local || setup.mode == .inMemory {
            HoraStore.cloudAttemptSucceeded(defaults) // nothing risky was started
        }
        var info = StoreInfo(setup, syncRequested: syncRequested)
        if crashed { info.problem = .stoppedAfterCrash }
        let model = AppModel(container: setup.container, storeInfo: info)
        // App Intents (Siri, Shortcuts, widgets, Live Activity buttons) drive this model.
        SessionCommands.handler = model
        // The Focus filter (iOS Settings → Focus) applies to this model; its state is
        // re-read from the system each time the app becomes active.
        FocusFilterBridge.handler = model
        model.readsSystemFocusFilter = true
        // Apple Watch companion: only where WatchConnectivity is supported (not iPad). Set up
        // here, so a launch in the background for a watch command finds the delegate.
        if let transport = PhoneWatchTransport() { model.attachWatchLink(transport: transport) }
        #if DEBUG
        DebugLaunch.apply(to: model)
        #endif
        _model = State(initialValue: model)
    }

    var body: some Scene {
        WindowGroup {
            StoreScopedRoot(model: model)
        }
        .commands { HoraCommands(model: model, typing: typing) }
    }
}

/// The app's views on the current store. When the store is reopened while running (iCloud
/// sync turned on), `storeGeneration` changes and everything below is rebuilt on the new
/// container, so no view keeps rows or queries of the old one.
private struct StoreScopedRoot: View {
    let model: AppModel
    /// Outside the rebuilt part, so a card that is closing isn't cut off by a reopen.
    @State private var explainerOverlay = ExplainerOverlay()

    var body: some View {
        RootView(showsSplash: model.storeGeneration == 0)
            .id(model.storeGeneration)
            .environment(model)
            .environment(model.controller)
            .environment(model.speech)
            .environment(model.learning)
            .environment(model.location)
            .environment(model.liveActivities)
            .environment(model.sync)
            .modelContainer(model.container)
            .onAppear { explainerOverlay.install(model: model) }
    }
}

#if DEBUG
/// Launch arguments that make screenshots and manual testing scriptable:
///   -seedSampleData       seed a few weeks of history if the store is empty
///   -resetData            wipe all data and settings first
///   -demoSession          install a running session with subtasks, already 18 min in
///   -demoOvertime         like -demoSession but past its planned time
///   -tab insights|settings
///   -hideFocus            don't auto-open the focus view for an active session
///   -newTimer <label>     open the new-timer sheet with this label
///   -latestSummary        show the summary of the most recent session
///   -dailyTarget <min>    set the daily target (normalised to off or 2–8 h)
///   -suggestionsOn        turn on routine suggestions
///   -focusFilter <spec>   simulate an active Hora Focus filter, e.g.
///                         alarm=off,suggestions=off,private=on,category=Work (any subset)
///   -alarmOn              turn on "Alarm when time's up" (asks for AlarmKit permission
///                         if it hasn't been asked; with -demoNearZero it rings in 30 s)
///   -privateDemo          make the demo session private
///   -sessionAlarm on|off  the demo session's own alarm choice (the bell in Focus)
///   -editTimer <label>    open Edit Timer for the card with this name
///   -timersScroll         scroll Timers part-way under the pinned card
///   -insightsBreakdown <weekday|time|category|trend>, -monthLog, -monthDay <n>
///   -syncOn               launch as if iCloud sync had been switched on earlier
///   -resetExplainers      forget which one-off explainers were seen
///   -showExplainer <id>   open one explainer (ids: ExplainerID raw values)
///   -openLearn            open Settings → Learn
///   -openCategories       open Settings → Categories
///   -openPlaces           open Settings → Places
///   -openPrivacyPolicy    open Settings → Privacy Policy
///   -simulateLocation <lat>,<lon> | notDetermined | denied | restricted | approximate |
///                         unavailable | imprecise   scripted location (no Core Location, no
///                         system prompt; see SimulatedLocationProvider)
///   -locationLearningOn   turn place learning on
///   -autoSave             turn calendar auto-save on
///   -finishNow            finish the (demo) session at launch
///   -calendarDefault <title>  choose the auto-save calendar by title (needs calendar access)
///   -calendarProbe…       log what EventKit exposes (see CalendarProbe)
///   -editQuickStart       open the Quick start editor
///   -demoEndNotice        show the "Timer ended" alert another device would cause
///   -insightsCategory <name>  filter Insights to one category
///   -windowSize <w>x<h>   lay the app out as if its window were this size (e.g. 1376x1032
///                         for a 13" iPad in landscape, 500x1300 for a narrow Split View),
///                         scaled down to fit the screen; layout checks only
/// (-skipIntro / -showIntro work in every build; see AppModel.init.)
enum DebugLaunch {
    static var windowSize: CGSize? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-windowSize"), i + 1 < args.count else { return nil }
        let parts = args[i + 1].split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }

    static func apply(to model: AppModel) {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-resetData") {
            model.deleteAllData()
            model.autoSaveToCalendar = false
            model.locationLearning = false
            model.chimeMinutes = 0
            model.dailyTargetMinutes = 0
            model.iCloudSyncEnabled = false
            model.calendarPrefs = CalendarPreferences()
            model.alarmOnTimeUp = false
            model.focusOverrides = .inactive
        }
        if args.contains("-seedSampleData"), ((try? model.context.fetchCount(FetchDescriptor<FocusSessionRecord>())) ?? 0) == 0 {
            SampleData.seed(into: model.context)
            model.locationLearning = true
            model.refreshLearning()
        }
        if args.contains("-demoSession") || args.contains("-demoOvertime") || args.contains("-demoNearZero") {
            let overtime = args.contains("-demoOvertime")
            let now = Date.now
            // -demoNearZero: 30 seconds left, to watch the Live Activity cross into overtime.
            let back: TimeInterval = overtime ? 31 * 60 : (args.contains("-demoNearZero") ? 28 * 60 - 30 : 24 * 60)
            let start = now.addingTimeInterval(-back)
            var s = SessionState.start(label: "Write thesis chapter", plannedDuration: 25 * 60, hueIndex: 3, symbol: "pencil.and.scribble", categoryID: Category.starters[1].id, at: start)
            s.renameSubtask(s.subtasks[0].id, to: "Outline")
            s.split(at: start.addingTimeInterval(7 * 60), nextName: "Draft intro")
            s.pause(at: start.addingTimeInterval(11 * 60))
            s.setPauseReason(.takingBreak)
            s.resume(at: start.addingTimeInterval(14 * 60))
            s.addNote("Email Sam about Friday", at: start.addingTimeInterval(16 * 60))
            model.controller.debugInstall(s)
            model.showFocus = true
        }
        if args.contains("-demoPaused") {
            model.controller.pause()
        }
        if let i = args.firstIndex(of: "-dailyTarget"), i + 1 < args.count, let m = Int(args[i + 1]) {
            model.dailyTargetMinutes = DailyTarget.normalize(m)
        }
        // -focusFilter alarm=off,suggestions=off,private=on,category=Work: as if a Focus
        // with the Hora filter were on (pinned: the system's real state doesn't replace it).
        if let i = args.firstIndex(of: "-focusFilter"), i + 1 < args.count {
            let categories = model.focusFilterCategories()
            model.focusOverrides = FocusOverrides.parse(args[i + 1]) { name in
                categories.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }?.id
            }
            model.focusFilterPinned = true
        }
        if args.contains("-privateDemo") { model.controller.setPrivate(true) }
        // -sessionAlarm on|off: the demo session's own alarm choice (the bell in Focus).
        if let i = args.firstIndex(of: "-sessionAlarm"), i + 1 < args.count {
            model.controller.setAlarm(args[i + 1] == "on" ? .on : (args[i + 1] == "off" ? .off : .default))
        }
        if args.contains("-suggestionsOn") { model.suggestTimers = true }
        if args.contains("-alarmOn") {
            model.alarmOnTimeUp = true
            if model.alarms.access == .notDetermined {
                Task {
                    _ = await model.alarms.requestAccess()
                    model.controller.broadcast()
                }
            }
        }
        if args.contains("-resetExplainers") { model.explainers.resetSeen() }
        if args.contains("-autoSave") { model.autoSaveToCalendar = true }
        // -calendarDefault <title>: choose a calendar by title (needs calendar list access).
        if let i = args.firstIndex(of: "-calendarDefault"), i + 1 < args.count,
           let o = model.calendar.writableCalendars().first(where: { $0.stored.title == args[i + 1] }) {
            model.calendarPrefs.defaultCalendar = o.stored
        }
        CalendarProbe.run(args: args)
        if args.contains("-finishNow") { model.finishActiveSession() }
        if let i = args.firstIndex(of: "-showExplainer"), i + 1 < args.count, let id = ExplainerID(rawValue: args[i + 1]) {
            model.explainers.replay(id)
        }
        if args.contains("-openCategories") {
            model.selectedTab = .settings
            model.openCategories = true
        }
        if args.contains("-openPlaces") {
            model.selectedTab = .settings
            model.openPlaces = true
        }
        if args.contains("-openPrivacyPolicy") {
            model.selectedTab = .settings
            model.openPrivacyPolicy = true
        }
        if args.contains("-locationLearningOn") { model.locationLearning = true }
        if args.contains("-openLearn") {
            model.selectedTab = .settings
            model.openLearn = true
        }
        if let i = args.firstIndex(of: "-tab"), i + 1 < args.count, let tab = AppTab(rawValue: args[i + 1]) {
            model.selectedTab = tab
        }
        if args.contains("-hideFocus") { model.showFocus = false }
        if args.contains("-demoEndNotice") {
            model.endNotice = TimerEndNotice(id: UUID(), label: "Reading", publicLabel: "Reading", reason: .replaced, deviceKind: "iPad",
                                             successorLabel: "Email", successorPublicLabel: "Email", endedAt: .now)
        }
        if let i = args.firstIndex(of: "-newTimer"), i + 1 < args.count {
            model.pendingNewTimerLabel = args[i + 1]
        }
        if let i = args.firstIndex(of: "-editTimer"), i + 1 < args.count {
            model.pendingEditTimerLabel = args[i + 1]
        }
        if args.contains("-latestSummary") {
            var d = FetchDescriptor<FocusSessionRecord>(sortBy: [SortDescriptor(\.finishedAt, order: .reverse)])
            d.fetchLimit = 1
            d.predicate = #Predicate { !$0.isBreak }
            if let r = try? model.context.fetch(d).first { model.summary = SummaryRoute(id: r.id, justFinished: true) }
        }
    }
}
#endif

#if DEBUG
/// -windowSize: the app laid out at a given window size (size class to match), scaled to
/// fit the screen, so landscape and narrow-window layouts can be checked from a script.
struct DebugWindowSize: ViewModifier {
    func body(content: Content) -> some View {
        if let size = DebugLaunch.windowSize {
            GeometryReader { proxy in
                let full = CGSize(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                                  height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom)
                let scale = min(1, full.width / size.width, full.height / size.height)
                content
                    .safeAreaPadding(.top, 24)
                    .safeAreaPadding(.bottom, 20)
                    .environment(\.horizontalSizeClass, size.width >= 700 ? .regular : .compact)
                    .environment(\.verticalSizeClass, size.height >= 700 ? .regular : .compact)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .scaleEffect(scale)
                    .frame(width: full.width, height: full.height)
                    .background(Color.black)
            }
            .ignoresSafeArea()
        } else {
            content
        }
    }
}
#endif
