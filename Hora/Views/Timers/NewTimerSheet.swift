import SwiftData
import SwiftUI

/// Create a timer (start now and/or save it as a card) or edit an existing card.
struct NewTimerSheet: View {
    let preset: TimerPreset?

    @Environment(AppModel.self) private var model
    @Environment(LearningService.self) private var learning
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var label = ""
    @State private var mode: DurationMode = .minutes(25)
    @State private var customMinutes = 30
    @State private var hueIndex = 0
    @State private var categoryID: UUID?
    @State private var symbol = "timer"
    @State private var saveAsCard = false
    @State private var isPrivate = false
    @State private var alarm: AlarmChoice = .default
    @State private var pendingReplace: PendingReplace?
    @Environment(\.openURL) private var openURL
    /// The active Focus filter's defaults were filled in (once, when the sheet opened).
    @State private var focusDefaultsApplied = false
    @FocusState private var labelFocused: Bool

    enum DurationMode: Hashable {
        case minutes(Int)
        case custom
        case open
    }

    private let presetMinutes = [5, 15, 25, 50]

    init(preset: TimerPreset?, initialLabel: String = "") {
        self.preset = preset
        _label = State(initialValue: initialLabel)
        if let preset {
            _label = State(initialValue: preset.label)
            _hueIndex = State(initialValue: preset.hueIndex)
            _categoryID = State(initialValue: preset.categoryID)
            _symbol = State(initialValue: preset.symbol)
            _isPrivate = State(initialValue: preset.isPrivate)
            _alarm = State(initialValue: preset.alarmChoice)
            if preset.minutes == 0 {
                _mode = State(initialValue: .open)
            } else if [5, 15, 25, 50].contains(preset.minutes) {
                _mode = State(initialValue: .minutes(preset.minutes))
            } else {
                _mode = State(initialValue: .custom)
                _customMinutes = State(initialValue: preset.minutes)
            }
        } else {
            _hueIndex = State(initialValue: Int.random(in: 0..<Palette.hues.count))
        }
    }

    private var plannedMinutes: Double? {
        switch mode {
        case .minutes(let m): Double(m)
        case .custom: Double(customMinutes)
        case .open: nil
        }
    }

    private var color: Color { Palette.color(hueIndex) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    labelSection
                    if preset == nil { suggestionsSection }
                    durationSection
                    realityCheck
                    appearanceSection
                    VStack(spacing: 0) {
                        Toggle(isOn: Binding(get: { isPrivate }, set: { on in
                            isPrivate = on
                            if on { model.explainers.trigger(.privateTimers) }
                        })) {
                            HStack(spacing: 6) {
                                Label("Private", systemImage: "lock")
                                if preset == nil && isPrivate && model.focusPrivateByDefault { FocusMark() }
                            }
                        }
                        .tint(color)
                        .padding(14)
                        .accessibilityIdentifier("newTimer.private")
                        if model.alarms.isSupported {
                            Divider().padding(.leading, 14)
                            alarmRow
                        }
                        if preset == nil {
                            Divider().padding(.leading, 14)
                            Toggle(isOn: $saveAsCard) {
                                Label("Also save as a timer card", systemImage: "square.grid.2x2")
                            }
                            .tint(color)
                            .padding(14)
                            .accessibilityIdentifier("newTimer.saveAsCard")
                        }
                    }
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                }
                .padding()
                .readableWidth(620)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(preset == nil ? "New Timer" : "Edit Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if preset == nil {
                        Button("Start", action: start)
                            .fontWeight(.semibold)
                            .accessibilityIdentifier("newTimer.start")
                    } else {
                        Button("Save", action: savePreset)
                            .fontWeight(.semibold)
                    }
                }
            }
            .tint(color)
            .animation(.snappy, value: mode)
            .animation(.snappy, value: hueIndex)
        }
        .onAppear(perform: applyFocusDefaults)
        // On the sheet, outside its timer-colour tint (which would colour the default
        // button's text on its accent fill).
        .replaceDialog($pendingReplace, source: "newTimer") { _, mode in commit(replacing: mode) }
    }

    // MARK: Sections

    /// Alarm at zero for this timer: Default (the setting, or the Focus filter), On, Off.
    @ViewBuilder
    private var alarmRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Alarm", systemImage: alarm == .off ? "bell.slash" : "bell")
                Spacer(minLength: 12)
                Picker("Alarm", selection: Binding(get: { alarm }, set: { choice in
                    model.requestAlarmChoice(choice) { alarm = choice }
                })) {
                    ForEach(AlarmChoice.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityIdentifier("newTimer.alarm")
            }
            // Would ring, but iOS Settings doesn't allow it: say so, like Settings does.
            if model.alarms.access == .denied && AlarmPolicy.rings(choice: alarm, focusFilter: model.focusOverrides.alarm, setting: model.alarmOnTimeUp) {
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
                .font(.subheadline)
                .accessibilityIdentifier("newTimer.alarmDenied")
            }
        }
        .padding(14)
    }

    private var labelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What's it for?").font(.headline)
            HStack(spacing: 10) {
                TextField("e.g. Write intro, tidy desk", text: $label)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.done)
                    .focused($labelFocused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
                MicButton(text: $label, tint: color, size: 44)
            }
        }
    }

    @ViewBuilder
    private var suggestionsSection: some View {
        let suggestions = learning.suggestions(placeID: model.recentPlaceID, categoryKey: categoryID?.uuidString)
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Often around now").font(.subheadline).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions) { s in
                            Button {
                                label = s.label
                                if let m = s.typicalPlannedMinutes {
                                    let mi = Int(m.rounded())
                                    mode = presetMinutes.contains(mi) ? .minutes(mi) : .custom
                                    customMinutes = mi
                                }
                                Haptics.tap()
                            } label: {
                                Text(s.label)
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(Capsule().fill(label == s.label ? color.opacity(0.3) : color.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                    }
        }
    }

    private var durationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How long?").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(presetMinutes, id: \.self) { m in
                    chip("\(m) min", selected: mode == .minutes(m)) { mode = .minutes(m) }
                }
                chip("Custom", selected: mode == .custom) { mode = .custom }
                chip("Count up", selected: mode == .open) { mode = .open }
            }
            if mode == .custom {
                Picker("Minutes", selection: $customMinutes) {
                    ForEach(Array(stride(from: 1, through: 240, by: 1)), id: \.self) { m in
                        Text("\(m) min").tag(m)
                    }
                }
                .pickerStyle(.wheel)
                .frame(height: 140)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
            }
        }
    }

    @ViewBuilder
    private var realityCheck: some View {
        if let p = learning.prediction(label: label, plannedMinutes: plannedMinutes, placeID: model.recentPlaceID, categoryKey: categoryID?.uuidString) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lightbulb.max")
                    .font(.title3)
                    .foregroundStyle(color)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Reality check").font(.subheadline.weight(.semibold))
                    Text(realityText(p))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    if let planned = plannedMinutes, p.wallMinutes > planned * 1.1 {
                        Button("Plan \(Format.humanMinutes(roundedMinutes(p.focusedMinutes))) instead") {
                            let m = Int(roundedMinutes(p.focusedMinutes))
                            customMinutes = m
                            mode = presetMinutes.contains(m) ? .minutes(m) : .custom
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.top, 2)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HueCardBackground(color: color))
            .transition(.opacity.combined(with: .move(edge: .top)))
            .onAppear { model.explainers.trigger(.learning) }
        }
    }

    private func realityText(_ p: DurationPrediction) -> String {
        let focus = Format.humanMinutes(roundedMinutes(p.focusedMinutes))
        let wall = Format.humanMinutes(roundedMinutes(p.wallMinutes))
        return "Usually \(focus) of focus, \(wall) start to finish (\(p.similarSessions) similar sessions)."
    }

    private func roundedMinutes(_ m: Double) -> Double {
        m < 10 ? m.rounded() : (m / 5).rounded() * 5
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("Category").font(.headline)
                if preset == nil, let id = categoryID, id == model.focusDefaultCategoryID { FocusMark() }
            }
            CategoryPicker(categoryID: $categoryID, hueIndex: $hueIndex)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                ForEach(Palette.symbols + ["infinity"], id: \.self) { s in
                    Image(systemName: s)
                        .font(.body.weight(.medium))
                        .frame(width: 44, height: 44)
                        .foregroundStyle(symbol == s ? .white : color)
                        .background(Circle().fill(symbol == s ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color.opacity(0.12))))
                        .onTapGesture { symbol = s }
                        .accessibilityLabel(s.replacingOccurrences(of: ".", with: " "))
                        .accessibilityAddTraits(symbol == s ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(selected ? .white : color)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color.opacity(0.12))))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Actions

    /// What Start starts. The Focus defaults are already on screen (and may have been
    /// changed): as chosen.
    private var request: StartRequest {
        StartRequest(label: label.trimmingCharacters(in: .whitespacesAndNewlines), minutes: plannedMinutes, hueIndex: hueIndex,
                     symbol: symbol, categoryID: categoryID, isPrivate: isPrivate, alarm: alarm, focusDefaults: false)
    }

    private func start() {
        switch model.startDecision(for: request) {
        case .start: commit(replacing: nil)
        case .replaceSilently: commit(replacing: .discard)
        case .ask(let prompt): pendingReplace = PendingReplace(source: "newTimer", request: request, prompt: prompt)
        }
    }

    private func commit(replacing mode: ReplaceMode?) {
        let request = request
        var created: TimerPreset?
        if saveAsCard {
            let p = TimerPreset(label: request.label.isEmpty ? "Timer" : request.label, minutes: Int(plannedMinutes ?? 0), hueIndex: hueIndex, symbol: symbol)
            p.categoryID = categoryID
            p.isPrivate = isPrivate
            p.alarmChoice = alarm
            context.insert(p)
            created = p
        }
        dismiss()
        model.start(request, replacing: mode, preset: created)
    }

    /// A new timer under a Focus filter starts with its category and privacy preselected.
    private func applyFocusDefaults() {
        guard preset == nil, !focusDefaultsApplied else { return }
        focusDefaultsApplied = true
        if categoryID == nil, let id = model.focusDefaultCategoryID, let c = model.category(id: id) {
            categoryID = id
            hueIndex = c.hueIndex
        }
        if model.focusPrivateByDefault { isPrivate = true }
    }

    private func savePreset() {
        guard let preset else { return }
        preset.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        preset.minutes = Int(plannedMinutes ?? 0)
        preset.hueIndex = hueIndex
        preset.categoryID = categoryID
        preset.symbol = symbol
        preset.isPrivate = isPrivate
        preset.alarmChoice = alarm
        try? context.save()
        dismiss()
    }
}

/// A small moon: this value comes from the active Focus filter.
struct FocusMark: View {
    var body: some View {
        Image(systemName: "moon.fill")
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Set by Focus")
            .accessibilityIdentifier("focusMark")
    }
}
