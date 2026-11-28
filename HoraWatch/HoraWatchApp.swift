import SwiftUI
import WatchConnectivity

@main
struct HoraWatchApp: App {
    @State private var store = WatchApp.store

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(store)
        }
        // Woken in the background with data from the iPhone (e.g. for a complication):
        // let WatchConnectivity deliver it before the task ends.
        .backgroundTask(.watchConnectivity) {
            await WatchApp.drain()
        }
    }
}

/// One store and one WatchConnectivity delegate per process, set up at launch (also when
/// the system launches Hora in the background to deliver data).
@MainActor
enum WatchApp {
    static let store: WatchStore = {
        let store = WatchStore()
        #if DEBUG
        if WatchDebugLaunch.apply(to: store) { return store }
        #endif
        store.connect(WatchClientTransport())
        #if DEBUG
        WatchDebugLaunch.scheduleAutoCommand(store)
        WatchDebugLaunch.scheduleShortcut(store)
        #endif
        return store
    }()

    static func drain() async {
        _ = store
        for _ in 0..<20 where WCSession.default.hasContentPending {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
}
