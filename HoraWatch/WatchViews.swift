import SwiftUI

struct WatchRootView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Group {
                if showsCustomDemo {
                    CustomTimerView()
                } else if let session = store.session {
                    TabView {
                        RunningView(session: session)
                        StartsList()
                    }
                    .tabViewStyle(.verticalPage)
                } else {
                    StartsList()
                }
            }
        }
        .confirmationDialog(confirmTitle, isPresented: replaceShown, titleVisibility: .visible) {
            if let running = store.session {
                Button(WatchReplaceCopy.button(running: running)) { store.confirmReplace() }
            }
            Button("Cancel", role: .cancel) { store.pendingReplace = nil }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            store.sceneActive = phase == .active
        }
    }

    /// Debug: `-demoCustom` opens the Custom timer screen (for screenshots).
    private var showsCustomDemo: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-demoCustom")
        #else
        false
        #endif
    }

    private var confirmTitle: String {
        store.session.map { WatchReplaceCopy.title(running: $0) } ?? ""
    }

    private var replaceShown: Binding<Bool> {
        Binding(get: { store.pendingReplace != nil && store.session != nil },
                set: { if !$0 { store.pendingReplace = nil } })
    }
}

// MARK: - Running

struct RunningView: View {
    let session: WatchSession
    @Environment(WatchStore.self) private var store
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let first = WatchFace.make(session, now: .now)
        TimelineView(WatchFaceSchedule(running: session.state.isRunning, reachesZeroAt: first.reachesZeroAt)) { context in
            let face = WatchFace.make(session, now: context.date)
            content(face)
        }
        .task(id: first.reachesZeroAt) {
            // Haptic at zero while Hora is on screen (otherwise the iPhone's notification
            // reaches the wrist the way iOS forwards notifications).
            guard let zero = first.reachesZeroAt else { return }
            let wait = zero.timeIntervalSinceNow
            guard wait > 0 else { return }
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, scenePhase == .active else { return }
            store.reachedZero(zero)
        }
    }

    private func content(_ face: WatchFace) -> some View {
        let color = Palette.color(face.hueIndex)
        return VStack(spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: face.symbol).imageScale(.small)
                Text(face.label).lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(dimmed ? Color.secondary : color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)

            WatchDial(face: face, dimmed: dimmed)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 2)

            clock(face)
                .font(.system(size: 32, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(face.phase == .overtime ? Palette.overtime : .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityLabel(face.clockText(at: .now))

            status(face)
        }
        .toolbar {
            if !dimmed {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { store.pauseOrResume() } label: {
                        Label(face.isPaused ? "Resume" : "Pause", systemImage: face.isPaused ? "play.fill" : "pause.fill")
                    }
                    .tint(color)
                    .accessibilityIdentifier("watch.pause")
                    if !face.isBreak {
                        Button { store.split() } label: { Label("Split", systemImage: "arrow.triangle.branch") }
                            .accessibilityIdentifier("watch.split")
                    }
                    Button { store.finish() } label: { Label("Finish", systemImage: "checkmark") }
                        .tint(.green)
                        .accessibilityIdentifier("watch.finish")
                }
            }
        }
        .disabled(store.inFlight)
    }

    @ViewBuilder
    private func clock(_ face: WatchFace) -> some View {
        switch face.clock {
        case .countdown(let starts, let ends):
            Text(timerInterval: min(starts, ends)...ends, countsDown: true)
        case .countUp(let from):
            Text(timerInterval: from...Date.distantFuture, countsDown: false)
        case .overtime(let since):
            HStack(spacing: 0) {
                Text("+")
                Text(timerInterval: since...Date.distantFuture, countsDown: false)
            }
        case .frozen:
            Text(face.clockText(at: .now))
        }
    }

    @ViewBuilder
    private func status(_ face: WatchFace) -> some View {
        HStack(spacing: 4) {
            if store.isWaiting {
                Image(systemName: "iphone.slash").imageScale(.small)
                Text("Waiting for iPhone")
            } else if let subtask = face.subtask, face.phase != .paused {
                Text(subtask).lineLimit(1)
            } else {
                Text(face.stateTitle)
            }
        }
        .font(.caption2)
        .foregroundStyle(store.isWaiting ? Color.secondary : (face.phase == .overtime ? Palette.overtime : .secondary))
        .accessibilityIdentifier("watch.status")
    }
}

// MARK: - Starts

struct StartsList: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        List {
            if store.context == nil {
                Text("Open Hora on your iPhone to see your timers here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
            ForEach(store.starts) { start in
                Button { store.tap(start) } label: { StartRow(start: start) }
                    .listItemTint(Palette.color(start.hueIndex).opacity(0.35))
                    .accessibilityIdentifier("watch.start.\(start.kind.rawValue)")
            }
            NavigationLink {
                CustomTimerView()
            } label: {
                HStack(spacing: 8) {
                    SymbolBadge(symbol: "slider.horizontal.3", color: .gray, size: 28)
                    Text("Custom").font(.headline)
                }
                .padding(.vertical, 2)
            }
            .accessibilityIdentifier("watch.start.custom")
            if store.isWaiting && store.session == nil {
                Label("Waiting for iPhone", systemImage: "iphone.slash")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Hora")
        .disabled(store.inFlight)
        .overlay {
            if store.inFlight { ProgressView() }
        }
    }
}

/// A timer of any length: turn the Digital Crown, tap Start. Remembers the last length.
struct CustomTimerView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage(WatchCustomTimer.defaultsKey) private var minutes = WatchCustomTimer.defaultMinutes

    var body: some View {
        VStack(spacing: 6) {
            Picker("Minutes", selection: $minutes) {
                ForEach(WatchCustomTimer.choices, id: \.self) { m in
                    Text(WatchCustomTimer.label(m)).tag(m)
                }
            }
            .labelsHidden()
            .pickerStyle(.wheel)
            .accessibilityIdentifier("watch.custom.minutes")
            Button {
                store.tap(.custom(minutes: minutes))
                dismiss()
            } label: {
                Label("Start", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.color(3))
            .accessibilityIdentifier("watch.custom.start")
        }
        .navigationTitle("Custom")
    }
}

struct StartRow: View {
    let start: WatchStart

    var body: some View {
        HStack(spacing: 8) {
            SymbolBadge(symbol: start.symbol, color: Palette.color(start.hueIndex), size: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text(start.name).font(.headline).lineLimit(1)
                if let detail = start.detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
