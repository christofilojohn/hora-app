import SwiftUI
import UserNotifications

/// First-run introduction: six short pages (five where AlarmKit doesn't exist), skippable
/// at any point. Nothing is requested unless the person taps the button for it (the alarm
/// page, the last page). Re-openable from Settings.
struct IntroView: View {
    @Environment(AppModel.self) private var model
    @State private var page = IntroView.initialPage

    /// The alarm page is left out where AlarmKit doesn't exist (e.g. on a Mac).
    private var showsAlarmPage: Bool { model.alarms.isSupported }
    private var pageCount: Int { showsAlarmPage ? 6 : 5 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if page < pageCount - 1 {
                    Button("Skip") { close() }
                        .font(.body.weight(.medium))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .accessibilityIdentifier("intro.skip")
                }
            }
            .frame(height: 52)

            TabView(selection: $page) {
                WelcomePage().tag(0)
                ShrinkPage(isVisible: page == 1).tag(1)
                NameSplitPage().tag(2)
                LearnPage().tag(3)
                if showsAlarmPage {
                    AlarmPage { withAnimation { page += 1 } }.tag(4)
                }
                ExtrasPage().tag(pageCount - 1)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .animation(.easeInOut, value: page)

            VStack(spacing: 16) {
                PageDots(count: pageCount, current: page)
                Button {
                    if page < pageCount - 1 {
                        withAnimation { page += 1 }
                    } else {
                        close()
                    }
                } label: {
                    Text(page < pageCount - 1 ? "Next" : "Start using Hora")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color("LaunchBackground"))
                .frame(maxWidth: 520)
                .accessibilityIdentifier(page < pageCount - 1 ? "intro.next" : "intro.done")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .onAppear { page = min(page, pageCount - 1) }
    }

    private static var initialPage: Int {
        #if DEBUG
        // Screenshot helper: -introPage <0...5> (4 is the alarm page).
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-introPage"), i + 1 < args.count, let n = Int(args[i + 1]) { return max(0, min(5, n)) }
        #endif
        return 0
    }

    private func close() {
        // The alarm question was on the way (answered or skipped): its card won't ask again.
        model.explainers.markSeen(.alarm)
        model.hasSeenIntro = true
        withAnimation { model.showIntro = false }
    }
}

private struct PageDots: View {
    let count: Int
    let current: Int
    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Color.primary.opacity(0.8) : Color.primary.opacity(0.2))
                    .frame(width: i == current ? 18 : 7, height: 7)
            }
        }
        .animation(.snappy, value: current)
        .accessibilityElement()
        .accessibilityLabel("Page \(current + 1) of \(count)")
    }
}

/// Shared page layout: art on top, a title, a few calm sentences.
private struct IntroPage<Art: View, Extra: View>: View {
    let title: String
    let text: String
    var artHeight: CGFloat = 220
    @ViewBuilder let art: Art
    @ViewBuilder let extra: Extra

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                art
                    .frame(maxWidth: artHeight, maxHeight: artHeight)
                    .containerRelativeFrame(.vertical) { h, _ in min(artHeight, h * 0.34) }
                    .padding(.top, 8)
                Text(title)
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("intro.title")
                Text(text)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                extra
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 16)
            .readableWidth(600)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Shorter than the page: centred vertically (tall iPads), still scrolls if taller.
        .defaultScrollAnchor(.center, for: .alignment)
    }
}

extension IntroPage where Extra == EmptyView {
    init(title: String, text: String, @ViewBuilder art: () -> Art) {
        self.init(title: title, text: text, art: art, extra: { EmptyView() })
    }
}

// MARK: Pages

private struct WelcomePage: View {
    var body: some View {
        IntroPage(title: "Welcome to Hora", text: "A calm timer for brains that lose track of time.") {
            BrandMark(fraction: BrandMark.launchFraction)
                .frame(maxWidth: 180, maxHeight: 180).aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.08), radius: 12, y: 6)
        }
    }
}

private struct ShrinkPage: View {
    let isVisible: Bool

    var body: some View {
        IntroPage(title: "See time shrink", text: "The disc gets smaller as time runs out.") {
            ExplainerArtView(art: .shrinkingDisc, color: Palette.color(3))
                .frame(maxWidth: 200, maxHeight: 200).aspectRatio(1, contentMode: .fit)
                .accessibilityLabel("A coloured disc shrinking as time passes")
        }
    }
}

private struct NameSplitPage: View {
    var body: some View {
        IntroPage(title: "Running over is fine", text: "At zero it keeps counting. Finish your thought.") {
            ExplainerArtView(art: .overtimeRing, color: Palette.color(0))
                .frame(maxWidth: 200, maxHeight: 200).aspectRatio(1, contentMode: .fit)
        }
    }
}

private struct LearnPage: View {
    var body: some View {
        IntroPage(title: "It learns your real durations", text: "Privately, on your \(DeviceNoun.name).") {
            ExplainerArtView(art: .symbol("lightbulb.max.fill"), color: Palette.color(9))
                .frame(maxWidth: 200, maxHeight: 200).aspectRatio(1, contentMode: .fit)
        }
    }
}

/// Ring like an alarm at zero, or just a notification? Sets "Alarm when time's up";
/// each timer can still choose for itself.
private struct AlarmPage: View {
    @Environment(AppModel.self) private var model
    /// Moves on once a choice is made.
    let next: () -> Void
    @State private var chosen: Bool?

    var body: some View {
        IntroPage(title: "Ring like an alarm?", text: "You can change it for each timer.", artHeight: 180) {
            ExplainerArtView(art: .symbol("alarm.waves.left.and.right.fill"), color: Palette.color(0))
                .frame(maxWidth: 180, maxHeight: 180).aspectRatio(1, contentMode: .fit)
                .accessibilityHidden(true)
        } extra: {
            VStack(spacing: 12) {
                Button {
                    chosen = true
                    model.alarmOnTimeUp = true
                    // Asked here, in the foreground, on the person's tap. If they say no,
                    // the setting stays on and Settings says "Alarms are off for Hora".
                    Task {
                        if model.alarms.access == .notDetermined { _ = await model.alarms.requestAccess() }
                        model.controller.broadcast()
                        next()
                    }
                } label: {
                    Label("Ring as an alarm", systemImage: chosen == true ? "checkmark" : "alarm")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .tint(Palette.color(0))
                .accessibilityIdentifier("intro.alarm.on")
                Button {
                    chosen = false
                    model.alarmOnTimeUp = false
                    next()
                } label: {
                    Label("Just a notification", systemImage: chosen == false ? "checkmark" : "bell")
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderless)
                .tint(.secondary)
                .accessibilityIdentifier("intro.alarm.off")
            }
            .frame(maxWidth: 420)
            .padding(.top, 4)
        }
        .onAppear { if chosen == nil && model.alarmOnTimeUp { chosen = true } }
    }
}

private struct ExtrasPage: View {
    @Environment(AppModel.self) private var model
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined

    var body: some View {
        IntroPage(title: "Optional extras", text: "Nothing is asked for unless you tap it.", artHeight: 90) {
            ExplainerArtView(art: .symbol("slider.horizontal.3"), color: .teal)
                .frame(maxWidth: 90, maxHeight: 90).aspectRatio(1, contentMode: .fit)
        } extra: {
            VStack(spacing: 10) {
                ExtraRow(symbol: "bell", color: .orange, title: "Notifications",
                         action: notificationStatus == .notDetermined ? "Allow" : nil,
                         state: notificationStatus == .notDetermined ? nil : (notificationStatus == .denied ? "Off" : "On")) {
                    Task {
                        await model.notifications.requestAuthorizationIfNeeded()
                        notificationStatus = model.notifications.authorization
                    }
                }
                ExtraRow(symbol: "calendar.badge.plus", color: .red, title: "Calendar auto-save",
                         action: model.autoSaveToCalendar ? nil : "Turn on",
                         state: model.autoSaveToCalendar ? "On" : nil) {
                    Task { model.autoSaveToCalendar = await model.calendar.requestWriteAccess() }
                }
                ExtraRow(symbol: "mappin.and.ellipse", color: .mint, title: "Place learning",
                         action: model.locationLearning ? nil : "Set up",
                         state: model.locationLearning ? "On" : nil) {
                    model.explainers.replay(.location)
                }
                ExtraRow(symbol: "icloud", color: .blue, title: "iCloud sync",
                         action: model.iCloudSyncEnabled ? nil : "Turn on",
                         state: model.iCloudSyncEnabled ? "Next launch" : nil) {
                    model.explainers.replay(.iCloud)
                }
            }
            .padding(.top, 4)
        }
        .task {
            await model.notifications.refreshStatus()
            notificationStatus = model.notifications.authorization
        }
    }
}

private struct ExtraRow: View {
    let symbol: String
    let color: Color
    let title: String
    let action: String?
    let state: String?
    let perform: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 30)
            Text(title).font(.body.weight(.semibold))
            Spacer(minLength: 4)
            if let action {
                Button(action, action: perform)
                    .buttonStyle(.bordered)
                    .tint(color)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityLabel("\(action): \(title)")
            } else if let state {
                Text(state)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
    }
}
