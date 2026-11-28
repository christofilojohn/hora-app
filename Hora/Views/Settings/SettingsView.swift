import AVFoundation
import Speech
import SwiftData
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(LocationService.self) private var location
    @Environment(LiveActivityService.self) private var liveActivities
    @Environment(SyncMonitor.self) private var sync
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Query private var places: [Place]

    @State private var confirmDeleteAll = false
    @State private var confirmDeletePlaces = false
    #if DEBUG
    @State private var creatingCloudSchema = false
    @State private var cloudSchemaResult: String?
    #endif
    @State private var exportURL: URL?
    @State private var exportError: String?
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var permissionsTick = 0

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    NavigationLink(value: SettingsRoute.learn) {
                        Label("Learn", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("settings.learn")
                    NavigationLink(value: SettingsRoute.categories) {
                        Label("Categories", systemImage: "paintpalette")
                    }
                    .accessibilityIdentifier("settings.categories")
                    NavigationLink(value: SettingsRoute.privacy) {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("settings.privacyPolicy")
                }

                Section {
                    Toggle(isOn: $model.autoSaveToCalendar) {
                        Label("Auto-save to Calendar", systemImage: "calendar.badge.plus")
                    }
                    .onChange(of: model.autoSaveToCalendar) { _, on in
                        if on { Task { _ = await model.calendar.requestWriteAccess(); permissionsTick += 1 } }
                    }
                    CalendarChoiceRow(title: "Calendar", defaultLabel: "Default", selection: $model.calendarPrefs.defaultCalendar)
                    // iPads have no Taptic Engine: the setting would do nothing there.
                    if UIDevice.current.userInterfaceIdiom == .phone {
                        Picker(selection: $model.chimeMinutes) {
                            Text("Off").tag(0)
                            ForEach([5, 10, 15, 20, 30], id: \.self) { Text("Every \($0) min").tag($0) }
                        } label: {
                            Label("Gentle haptic", systemImage: "waveform.path")
                        }
                    }
                    alarmRows
                    Toggle(isOn: $model.pauseFromLockScreen) {
                        Label("Pause from Lock Screen", systemImage: "lock.open")
                    }
                    .accessibilityIdentifier("settings.pauseFromLockScreen")
                    Picker(selection: $model.dailyTargetMinutes) {
                        Text("Off").tag(0)
                        ForEach(DailyTarget.options, id: \.self) { Text(Format.humanMinutes(Double($0))).tag($0) }
                    } label: {
                        Label("Daily target", systemImage: "sun.horizon")
                    }
                    if let forced = model.focusOverrides.suggestions {
                        Toggle(isOn: .constant(forced)) {
                            FocusOverrideLabel(title: "Suggest my usual timers", systemImage: "bell.and.waveform")
                        }
                        .disabled(true)
                        .accessibilityIdentifier("settings.suggestions")
                    } else {
                        Toggle(isOn: Binding(get: { model.suggestTimers }, set: { model.requestSuggestTimers($0) })) {
                            Label("Suggest my usual timers", systemImage: "bell.and.waveform")
                        }
                        .accessibilityIdentifier("settings.suggestions")
                    }
                    focusNewTimersRow
                    LabeledContent {
                        Text(liveActivities.areEnabled ? "On" : "Off in iOS Settings").foregroundStyle(.secondary)
                    } label: {
                        Label("Live Activity", systemImage: "platter.filled.top.iphone")
                    }
                } header: {
                    Text("Sessions")
                }

                syncSection

                Section {
                    Toggle(isOn: Binding(
                        get: { model.locationLearning },
                        set: { on in
                            // The location card is the pre-permission screen: it comes first.
                            if on { model.explainers.replay(.location) } else { model.locationLearning = false }
                        }
                    )) {
                        Label("Learn from places", systemImage: "mappin.and.ellipse")
                    }
                    // Always reachable: a place can be added before any session.
                    NavigationLink(value: SettingsRoute.places) {
                        LabeledContent("Places", value: "\(places.count)")
                    }
                    .accessibilityIdentifier("settings.places")
                    if !places.isEmpty {
                        Button("Delete all place data", role: .destructive) { confirmDeletePlaces = true }
                    }
                } header: {
                    Text("Location")
                }

                Section("Permissions") {
                    permissionRow("Notifications", symbol: "bell", value: notificationText)
                    permissionRow("Microphone", symbol: "mic", value: micText)
                    permissionRow("Speech recognition", symbol: "waveform", value: speechText)
                    permissionRow("Calendar", symbol: "calendar", value: model.calendar.statusText)
                    permissionRow("Location", symbol: "location", value: location.statusText)
                    if model.alarms.isSupported {
                        permissionRow("Alarms", symbol: "alarm", value: alarmAccessText)
                    }
                    Button("Open iOS Settings for Hora") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
                .id(permissionsTick)

                Section {
                    LabeledContent("Label matching", value: model.learning.similarityDescription)
                    LabeledContent("Sessions learned from", value: "\(model.learning.sampleCount)")
                } header: {
                    Text("On-device learning")
                }

                Section("Your data") {
                    Button {
                        do { exportURL = try model.exportHistory() } catch { exportError = error.localizedDescription }
                    } label: {
                        Label("Export history as JSON", systemImage: "square.and.arrow.up")
                    }
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label("Share \(exportURL.lastPathComponent)", systemImage: "doc")
                        }
                    }
                    Button(role: .destructive) {
                        confirmDeleteAll = true
                    } label: {
                        Label("Delete all data", systemImage: "trash")
                    }
                    if let error = model.storeInfo.storeError {
                        Label("Hora couldn't open its data file this time, so changes made now won't be kept. Restart Hora to try again. (\(error))", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }


                #if DEBUG
                Section("Debug") {
                    Button("Seed sample history") {
                        SampleData.seed(into: model.context)
                        model.refreshLearning()
                        model.banner = "Added sample sessions"
                    }
                    // Creates every record type and field in CloudKit's Development
                    // environment, ready to deploy to Production in the CloudKit Console.
                    Button(creatingCloudSchema ? "Creating iCloud schema…" : "Create iCloud schema (Development)") {
                        creatingCloudSchema = true
                        let id = HoraStore.configuredCloudKitContainerID
                        Task {
                            let result: String
                            do {
                                try await Task.detached { try await CloudSchemaSetup.createDevelopmentSchema(containerID: id) }.value
                                result = "iCloud schema created. Deploy it in the CloudKit Console."
                            } catch {
                                result = "Schema failed: \(error.localizedDescription)"
                            }
                            creatingCloudSchema = false
                            cloudSchemaResult = result
                        }
                    }
                    .disabled(creatingCloudSchema)
                    .accessibilityIdentifier("debug.cloudSchema")
                    if let cloudSchemaResult {
                        Text(cloudSchemaResult).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                #endif

                Section {
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1")
                }
            }
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Settings")
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .learn: LearnView()
                case .categories: CategoriesView()
                case .places: PlacesView()
                case .privacy: PrivacyPolicyView()
                }
            }
            .navigationDestination(isPresented: Binding(get: { model.openLearn }, set: { model.openLearn = $0 })) { LearnView() }
            .navigationDestination(isPresented: Binding(get: { model.openCategories }, set: { model.openCategories = $0 })) { CategoriesView() }
            .navigationDestination(isPresented: Binding(get: { model.openPlaces }, set: { model.openPlaces = $0 })) { PlacesView() }
            .navigationDestination(isPresented: Binding(get: { model.openPrivacyPolicy }, set: { model.openPrivacyPolicy = $0 })) { PrivacyPolicyView() }
            .onChange(of: model.locationLearning) { permissionsTick += 1 }
            // The first time a Focus is deciding something here, say where that comes from.
            .onAppear { if !model.focusOverrides.isEmpty { model.explainers.trigger(.focusFilter) } }
            .confirmationDialog("Delete all data?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete everything", role: .destructive) {
                    model.deleteAllData()
                    exportURL = nil
                    model.banner = "All data deleted"
                }
            } message: {
                Text(syncIsOn
                     ? "This removes every session and place from \(DeviceNoun.this) and from your iCloud (so from your other devices too), and resets your timer cards. Events already in your calendar stay there. This can’t be undone."
                     : "This removes every session and place from \(DeviceNoun.this) and resets your timer cards. Events already in your calendar stay there. This can’t be undone.")
            }
            .confirmationDialog("Delete place data?", isPresented: $confirmDeletePlaces, titleVisibility: .visible) {
                Button("Delete places", role: .destructive) { model.deleteAllPlaces() }
            } message: {
                Text("Removes all learned places and detaches them from your sessions. Your sessions stay.")
            }
            .alert("Couldn't export", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
                Button("OK") {}
            } message: {
                Text(exportError ?? "")
            }
            .task(id: permissionsTick) {
                notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { permissionsTick += 1 }
            }
        }
    }

    /// "Alarm when time's up". Hidden where AlarmKit doesn't exist; when it's on but not
    /// allowed, says so with a way to iOS Settings.
    @ViewBuilder
    private var alarmRows: some View {
        if model.alarms.isSupported {
            if let forced = model.focusOverrides.alarm {
                Toggle(isOn: .constant(forced)) {
                    FocusOverrideLabel(title: "Alarm when time's up", systemImage: "alarm")
                }
                .disabled(true)
                .accessibilityIdentifier("settings.alarm")
            } else {
                Toggle(isOn: Binding(get: { model.alarmOnTimeUp }, set: { model.requestAlarmOnTimeUp($0) })) {
                    Label("Alarm when time's up", systemImage: "alarm")
                }
                .accessibilityIdentifier("settings.alarm")
            }
            // A Focus can turn the alarm on before Hora was ever allowed to set one: asked
            // here, in the foreground, never from the background.
            if model.effectiveAlarmOn && model.alarms.access == .notDetermined && model.focusOverrides.alarm == true {
                Button {
                    Task {
                        _ = await model.alarms.requestAccess()
                        model.controller.broadcast()
                    }
                } label: {
                    LabeledContent {
                        Text("Allow")
                    } label: {
                        Label("Alarms aren't allowed yet", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                .accessibilityIdentifier("settings.alarmAllow")
            }
            if model.effectiveAlarmOn && model.alarms.access == .denied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    LabeledContent {
                        Text("Open Settings")
                    } label: {
                        Label("Alarms are off for Hora", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                .accessibilityIdentifier("settings.alarmDenied")
            }
        }
    }

    /// What the active Focus filter does to new timers (private, category), if anything.
    @ViewBuilder
    private var focusNewTimersRow: some View {
        let o = model.focusOverrides
        let category = model.focusDefaultCategoryID.flatMap { model.category(id: $0)?.name }
        let parts = (o.privateByDefault ? ["Private"] : []) + (category.map { [$0] } ?? [])
        if !parts.isEmpty {
            LabeledContent {
                HStack(spacing: 4) {
                    Image(systemName: "moon.fill").font(.caption)
                    Text(parts.joined(separator: " · "))
                }
                .foregroundStyle(.secondary)
            } label: {
                Label("New timers", systemImage: "plus.circle")
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue("\(parts.joined(separator: ", ")), set by Focus")
            .accessibilityIdentifier("settings.focusNewTimers")
        }
    }

    private var alarmAccessText: String {
        switch model.alarms.access {
        case .authorized: "Allowed"
        case .denied: "Not allowed"
        case .notDetermined: "Not asked yet"
        case .unsupported: "Not available"
        }
    }

    private var syncIsOn: Bool {
        if case .cloudKit = model.storeInfo.mode { return true }
        return false
    }

    private var syncStatus: SyncStatus {
        SyncStatus.make(requested: model.iCloudSyncEnabled, store: model.storeInfo, account: sync.account,
                        lastSync: sync.lastSync, lastError: sync.lastError)
    }

    @ViewBuilder
    private var syncSection: some View {
        @Bindable var model = model
        let status = syncStatus
        Section {
            Toggle(isOn: Binding(
                get: { model.iCloudSyncEnabled },
                set: { on in
                    // Turning on goes through the card that says where the data will live.
                    if on {
                        model.explainers.replay(.iCloud)
                    } else {
                        model.iCloudSyncEnabled = false
                    }
                }
            )) {
                Label("Sync with iCloud", systemImage: "icloud")
            }
            .accessibilityIdentifier("syncToggle")
            if status != .off {
                VStack(alignment: .leading, spacing: 4) {
                    Label(status.title, systemImage: status.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(statusColor(status))
                    if status.showsExplanation {
                        Text(status.explanation)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("syncStatus")
            }
        } header: {
            Text("iCloud")
        }
    }

    private func statusColor(_ status: SyncStatus) -> Color {
        switch status {
        case .on: .green
        case .unavailable: .orange
        default: .secondary
        }
    }

    private func permissionRow(_ title: String, symbol: String, value: String) -> some View {
        LabeledContent {
            Text(value).foregroundStyle(.secondary)
        } label: {
            Label(title, systemImage: symbol)
        }
    }

    private var notificationText: String {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: "Allowed"
        case .denied: "Not allowed"
        case .notDetermined: "Not asked yet"
        @unknown default: "Unknown"
        }
    }

    private var micText: String {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: "Allowed"
        case .denied: "Not allowed"
        case .undetermined: "Not asked yet"
        @unknown default: "Unknown"
        }
    }

    private var speechText: String {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: model.speech.supportsOnDevice ? "Allowed · on-device" : "Allowed · on-device unavailable"
        case .denied: "Not allowed"
        case .restricted: "Restricted"
        case .notDetermined: "Not asked yet"
        @unknown default: "Unknown"
        }
    }
}

/// The user's places: where the device is now ("You're at Library", or add it), and every
/// place with its session count. Tap to rename, swipe to delete (sessions stay).
struct PlacesView: View {
    @Environment(AppModel.self) private var model
    @Environment(LocationService.self) private var location
    @Environment(LearningService.self) private var learning
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Place.createdAt) private var places: [Place]

    enum Here: Equatable {
        /// Not looked yet (permission not asked, or nothing tapped).
        case idle
        case locating
        case found(LocationFix, placeID: UUID?)
        case problem(LocationProblem)
    }

    @State private var here: Here = .idle
    @State private var naming: NamingRoute?
    @State private var draft = ""

    /// What the name prompt is for.
    enum NamingRoute: Equatable {
        case new(LocationFix)
        case rename(UUID)
    }

    var body: some View {
        let counts = { _ = learning.revision; return model.sessionCountsByPlace() }()
        List {
            Section {
                hereRow
            }
            if !sortedPlaces(counts).isEmpty {
                Section {
                    ForEach(sortedPlaces(counts)) { place in
                        PlaceRow(place: place, sessions: counts[place.id] ?? 0, isHere: hereID == place.id) {
                            startRename(place)
                        }
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") { startRename(place) }
                            Button("Delete", systemImage: "trash", role: .destructive) { delete(place) }
                        }
                    }
                    .onDelete { offsets in
                        let list = sortedPlaces(counts)
                        for i in offsets { delete(list[i]) }
                    }
                } header: {
                    Text("Your places")
                }
            }
        }
        .navigationTitle("Places")
        .readableWidth(700)
        .background(Color(.systemGroupedBackground))
        .alert(naming.map(alertTitle) ?? "", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Home", text: $draft)
                .textInputAutocapitalization(.words)
                .accessibilityIdentifier("places.nameField")
            Button("Save") { saveName() }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { naming = nil }
        }
        .task {
            model.explainers.trigger(.places)
            // Already allowed: look once, to show which place you're at.
            if location.access == .allowed, here == .idle { await locate(askIfNeeded: false) }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from iOS Settings with location now allowed.
            if phase == .active, location.access.isAllowed, case .problem = here { Task { await locate(askIfNeeded: false) } }
        }
    }

    private var hereID: UUID? {
        if case .found(_, let id) = here { return id }
        return nil
    }

    private func sortedPlaces(_ counts: [UUID: Int]) -> [Place] {
        places.sorted { (counts[$0.id] ?? 0, $1.createdAt) > (counts[$1.id] ?? 0, $0.createdAt) }
    }

    @ViewBuilder
    private var hereRow: some View {
        switch here {
        case .idle:
            addButton { Task { await locate(askIfNeeded: true, thenName: true) } }
        case .locating:
            HStack(spacing: 12) {
                ProgressView()
                Text("Finding where you are…").foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("places.locating")
        case .found(let fix, let id):
            if let id, let place = places.first(where: { $0.id == id }) {
                HStack {
                    Label {
                        Text(place.name.isEmpty ? "You're at an unnamed place" : "You're at \(place.name)")
                    } icon: {
                        Image(systemName: "location.fill").foregroundStyle(.blue)
                    }
                    Spacer()
                    Button(place.name.isEmpty ? "Name it" : "Rename") { startRename(place) }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("places.renameHere")
                }
            } else {
                addButton { startNaming(fix) }
            }
        case .problem(let problem):
            problemRow(problem)
        }
    }

    private func addButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("Add this place", systemImage: "location.fill")
        }
        .accessibilityIdentifier("places.add")
    }

    @ViewBuilder
    private func problemRow(_ problem: LocationProblem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(problemText(problem), systemImage: "location.slash")
                .foregroundStyle(.secondary)
            switch problem {
            case .denied, .approximateOnly:
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("places.openSettings")
            case .restricted:
                EmptyView()
            case .imprecise, .unavailable, .notDetermined:
                Button("Try again") { Task { await locate(askIfNeeded: true, thenName: true) } }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("places.retry")
            }
        }
        .padding(.vertical, 2)
    }

    private func problemText(_ problem: LocationProblem) -> String {
        switch problem {
        case .denied: "Location is off for Hora."
        case .restricted: "Location is restricted on \(DeviceNoun.this)."
        case .approximateOnly: "Precise Location is off for Hora. Places need it."
        case .imprecise: "Couldn't get a precise enough reading."
        case .unavailable: "Couldn't find where you are."
        case .notDetermined: "Location hasn't been allowed yet."
        }
    }

    private func alertTitle(_ route: NamingRoute) -> String {
        switch route {
        case .new: "Name this place"
        case .rename: "Rename place"
        }
    }

    // MARK: Actions

    private func locate(askIfNeeded: Bool, thenName: Bool = false) async {
        here = .locating
        switch await model.locateHere(askIfNeeded: askIfNeeded) {
        case .problem(let problem):
            here = .problem(problem)
        case .found(let fix, let id):
            here = .found(fix, placeID: id)
            // Tapped "Add this place" somewhere new: straight to the name.
            if thenName, id == nil { startNaming(fix) }
        }
    }

    private func startNaming(_ fix: LocationFix) {
        draft = ""
        naming = .new(fix)
    }

    private func startRename(_ place: Place) {
        draft = place.name
        naming = .rename(place.id)
    }

    private func saveName() {
        defer { naming = nil }
        switch naming {
        case .new(let fix):
            let place = model.addPlace(named: draft, at: fix)
            here = .found(fix, placeID: place.id)
        case .rename(let id):
            if let place = places.first(where: { $0.id == id }) { model.renamePlace(place, to: draft) }
        case nil:
            break
        }
    }

    private func delete(_ place: Place) {
        if hereID == place.id, case .found(let fix, _) = here { here = .found(fix, placeID: nil) }
        withAnimation { model.deletePlace(place) }
    }
}

private struct PlaceRow: View {
    let place: Place
    let sessions: Int
    let isHere: Bool
    let rename: () -> Void

    var body: some View {
        Button(action: rename) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.displayName)
                        .foregroundStyle(place.name.isEmpty ? .secondary : .primary)
                    Text(sessions == 1 ? "1 session" : "\(sessions) sessions")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if isHere {
                    Label("Here", systemImage: "location.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                        .accessibilityLabel("You are here")
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Rename")
        .accessibilityIdentifier("places.row")
    }
}

/// A settings row's label while the active Focus filter decides its value: the title, and
/// under it a small moon and "Set by Focus".
struct FocusOverrideLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                HStack(spacing: 4) {
                    Image(systemName: "moon.fill")
                    Text("Set by Focus")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: systemImage)
        }
    }
}

enum SettingsRoute: Hashable {
    case learn
    case categories
    case places
    case privacy
}
