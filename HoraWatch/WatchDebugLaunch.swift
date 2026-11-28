#if DEBUG
import Foundation

/// Watch launch arguments for screenshots and link tests (Debug builds only).
///   -demoRunning | -demoPaused | -demoOvertime | -demoNearZero | -demoIdle
///   -demoWaiting   running, with a queued command ("Waiting for iPhone")
///   -demoConfirm   running, with the replace confirm open for "Reading"
///   -demoPrivate   with a demo session: make it private ("Focus session")
///   -demoCustom    with -demoIdle: the Custom timer screen
///   -demoAlarm     running, 20 seconds from zero, set to ring (the watch alarm)
/// A demo state never connects to the iPhone, so it stays as staged.
///   -autoCommand pause|resume|split|finish|justFive|start:<title>|startCancel:<title>   the real link: once a session (or,
///                  for justFive, any context) has arrived, send that command once
@MainActor
enum WatchDebugLaunch {
    static var args: [String] { ProcessInfo.processInfo.arguments }

    static var isDemo: Bool {
        args.contains { $0.hasPrefix("-demo") }
    }

    /// Stages a demo state. Returns whether one was staged (then the link stays off).
    static func apply(to store: WatchStore) -> Bool {
        guard isDemo else { return false }
        let now = Date.now
        var session: WatchSession?
        if !args.contains("-demoIdle") {
            var back: TimeInterval = 12 * 60 + 56
            if args.contains("-demoOvertime") { back = 31 * 60 + 5 }
            if args.contains("-demoNearZero") { back = 25 * 60 - 10 }
            if args.contains("-demoAlarm") { back = 25 * 60 - 20 }
            var s = SessionState.start(label: "Write thesis chapter", plannedDuration: 25 * 60, hueIndex: 3,
                                       symbol: "pencil.and.scribble", at: now.addingTimeInterval(-back))
            s.renameSubtask(s.subtasks[0].id, to: "Outline")
            s.split(at: now.addingTimeInterval(-back + 7 * 60), nextName: "Draft intro")
            if args.contains("-demoPrivate") { s.isPrivate = true }
            if args.contains("-demoPaused") { s.pause(at: now.addingTimeInterval(-40)) }
            session = WatchSession.make(from: s, now: now, rings: args.contains("-demoAlarm"))
        }
        let context = WatchContext(revision: now, session: session, starts: sampleStarts)
        store.apply(context)
        if args.contains("-demoWaiting"), let session {
            store.debugQueue(WatchCommand(action: .pause, sessionID: session.id, issuedAt: now))
        }
        if args.contains("-demoConfirm"), let reading = sampleStarts.first(where: { $0.title == "Reading" }) {
            store.debugReplace(reading)
        }
        return true
    }

    static var sampleStarts: [WatchStart] {
        func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "6B1A2C10-%04d-4D2E-9A51-4B41524F5301", n))! }
        return [
            WatchStart(kind: .card, ref: id(1), title: "Deep work", minutes: 50, hueIndex: 3, symbol: "brain.head.profile"),
            WatchStart(kind: .card, ref: id(2), title: "Inbox zero", minutes: 15, hueIndex: 5, symbol: "envelope"),
            WatchStart(kind: .card, ref: id(3), title: "Reading", minutes: 25, hueIndex: 0, symbol: "book"),
            WatchStart(kind: .card, ref: id(4), title: "Open-ended", minutes: nil, hueIndex: 2, symbol: "infinity"),
            WatchStart(kind: .quick, ref: id(2001), title: "", minutes: 15, hueIndex: 3, symbol: "timer"),
            WatchStart(kind: .quick, ref: id(2003), title: "", minutes: 25, hueIndex: 5, symbol: "timer"),
            .justFive,
        ]
    }

    /// -runShortcut toggle|start|finish|pause [minutes]: runs what the Shortcuts actions (and
    /// the Action button) run, over the real link.
    static func scheduleShortcut(_ store: WatchStore) {
        guard let i = args.firstIndex(of: "-runShortcut"), i + 1 < args.count,
              let action = WatchShortcutAction(rawValue: args[i + 1]) else { return }
        let minutes = (i + 2 < args.count ? Int(args[i + 2]) : nil) ?? 25
        Task {
            let said = await WatchShortcuts.run(action, minutes: minutes, store: store)
            print("HoraWatch shortcut \(action.rawValue): \(said)")
        }
    }

    /// -autoCommand <action>: drives the real link without touching the screen.
    static func scheduleAutoCommand(_ store: WatchStore) {
        guard let i = args.firstIndex(of: "-autoCommand"), i + 1 < args.count else { return }
        let action = args[i + 1]
        Task {
            for _ in 0..<120 {
                try? await Task.sleep(for: .milliseconds(500))
                if action == "justFive" {
                    guard store.context != nil else { continue }
                    store.tap(.justFive)
                    if store.pendingReplace != nil { store.confirmReplace() }
                    print("HoraWatch autoCommand sent: justFive")
                    return
                }
                // start:<title> taps that row of the start list (confirming the replace while a
                // timer runs); startCancel:<title> taps it and cancels the confirm.
                if action.hasPrefix("start:") || action.hasPrefix("startCancel:") {
                    let title = String(action.split(separator: ":", maxSplits: 1).last ?? "")
                    guard let start = store.context?.starts.first(where: { $0.title == title }) else { continue }
                    store.tap(start)
                    if action.hasPrefix("startCancel:") {
                        print("HoraWatch autoCommand confirm shown: \(store.pendingReplace != nil)")
                        store.pendingReplace = nil
                    } else if store.pendingReplace != nil {
                        store.confirmReplace()
                    }
                    print("HoraWatch autoCommand sent: \(action)")
                    return
                }
                guard let s = store.session else { continue }
                switch action {
                case "pause": if s.state.isRunning { store.pauseOrResume() } else { continue }
                case "resume": if !s.state.isRunning { store.pauseOrResume() } else { continue }
                case "split": store.split()
                case "finish": store.finish()
                default: return
                }
                print("HoraWatch autoCommand sent: \(action)")
                return
            }
        }
    }
}
#endif
