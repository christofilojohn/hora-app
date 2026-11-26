import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSplash = true
    @State private var explainerOverlay = ExplainerOverlay()
    @Namespace private var focusNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            Tab("Timers", systemImage: "timer", value: AppTab.timers) {
                TimersHomeView()
            }
            Tab("Insights", systemImage: "chart.bar.xaxis", value: AppTab.insights) {
                InsightsView()
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                SettingsView()
            }
        }
        // A tab bar on iPhone and in narrow windows; on iPad a top bar that opens into a
        // sidebar.
        .tabViewStyle(.sidebarAdaptable)
        .environment(\.focusTransition, focusNamespace)
        .fullScreenCover(isPresented: $model.showFocus) {
            FocusView()
                .readsHingePosture()
                #if DEBUG
                .modifier(DebugWindowSize())
                #endif
                // Grows out of (and shrinks back into) the pinned card on Timers. Without the
                // card on screen the system falls back to its standard cover animation.
                .modifier(FocusZoom(namespace: focusNamespace, enabled: !reduceMotion && model.selectedTab == .timers))
        }
        .sheet(item: $model.summary) { route in
            SessionSummaryView(recordID: route.id, justFinished: route.justFinished)
        }
        .overlay(alignment: .top) {
            if let banner = model.banner {
                BannerView(text: banner)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: banner) {
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation { model.banner = nil }
                    }
            }
        }
        .animation(.spring(duration: 0.4), value: model.banner)
        .overlay {
            if model.showIntro {
                IntroView()
                    .transition(.opacity.combined(with: .scale(scale: 1.02)))
                    .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: model.showIntro)
        .overlay {
            if showSplash {
                SplashView { withAnimation(.easeOut(duration: 0.35)) { showSplash = false } }
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .onAppear {
            model.controller.startTicking()
            explainerOverlay.install(model: model)
        }
        #if DEBUG
        .modifier(DebugWindowSize())
        #endif
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.sceneDidBecomeActive()
                model.controller.startTicking()
            } else if phase == .background {
                model.controller.stopTicking()
                model.sceneDidEnterBackground()
            }
        }
    }
}

private struct FocusZoom: ViewModifier {
    let namespace: Namespace.ID
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.navigationTransition(.zoom(sourceID: FocusTransition.sourceID, in: namespace))
        } else {
            content
        }
    }
}

struct BannerView: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .accessibilityAddTraits(.isStaticText)
    }
}
