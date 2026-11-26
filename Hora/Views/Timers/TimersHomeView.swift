import SwiftData
import SwiftUI

struct TimersHomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(SessionController.self) private var controller
    @Environment(\.modelContext) private var context
    @Query(sort: \TimerPreset.createdAt) private var presets: [TimerPreset]
    /// A bounded fetch: just enough recent sessions to fill "Recent" after merging repeats.
    @Query(FocusSessionRecord.recentDescriptor) private var records: [FocusSessionRecord]

    @State private var editor: EditorRoute?
    @State private var pendingReplace: PendingReplace?
    @State private var editingQuickStarts = false
    @State private var confirmDelete: FocusSessionRecord?
    @State private var scrollPosition = ScrollPosition(idType: String.self)
    @Environment(\.focusTransition) private var focusTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !controller.hasActiveSession {
                        JustFiveCard { model.startJustFive() }
                            .transition(.opacity)
                    }

                    if model.dailyTargetMinutes > 0 {
                        DailyTargetCard(focusedSeconds: model.todayFocusSeconds, targetMinutes: model.dailyTargetMinutes)
                    }

                    quickRow

                    section("Your timers") {
                        LazyVGrid(columns: AdaptiveGrid.columns(minimum: 150), spacing: 12) {
                            ForEach(presets) { preset in
                                PresetCard(preset: preset) { start(preset) }
                                    .replaceDialog($pendingReplace, source: "card.\(preset.id)")
                                    .contextMenu {
                                        Button("Edit", systemImage: "pencil") { editor = .edit(preset) }
                                        Button("Delete", systemImage: "trash", role: .destructive) {
                                            withAnimation { context.delete(preset); try? context.save() }
                                        }
                                    }
                            }
                            NewTimerTile { editor = .new }
                        }
                    }

                    if !recents.isEmpty {
                        section("Recent") {
                            VStack(spacing: 0) {
                                ForEach(recents) { r in
                                    RecentRow(record: r) {
                                        request(StartRequest(label: r.label, minutes: r.plannedSeconds.map { $0 / 60 }, hueIndex: r.hueIndex, symbol: r.symbol,
                                                             categoryID: r.categoryID, isPrivate: r.isPrivate), source: "recent.\(r.id)")
                                    } openSummary: {
                                        model.summary = SummaryRoute(id: r.id, justFinished: false)
                                    }
                                    .replaceDialog($pendingReplace, source: "recent.\(r.id)")
                                    .contextMenu {
                                        Button("Remove from Recents", systemImage: "eye.slash") {
                                            withAnimation(.snappy) { model.hideFromRecents(r) }
                                        }
                                        Button("Delete Session…", systemImage: "trash", role: .destructive) { confirmDelete = r }
                                    }
                                    .accessibilityAction(named: "Remove from Recents") { withAnimation(.snappy) { model.hideFromRecents(r) } }
                                    .accessibilityAction(named: "Delete session") { confirmDelete = r }
                                    .transition(.opacity)
                                    if r.id != recents.last?.id { Divider().padding(.leading, 60) }
                                }
                            }
                            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
                        }
                        .id("recent")
                    }
                }
                .padding(.horizontal, HomeMetrics.margin)
                .padding(.bottom, 24)
                .readableWidth(HomeMetrics.maxWidth)
                .scrollTargetLayout()
            }
            .scrollPosition($scrollPosition)
            // The running session is pinned under the title while everything else scrolls
            // beneath it. A safe-area *bar* (not inset): the system's soft scroll-edge effect
            // runs under the title and the card as one surface, so content fades and blurs
            // away progressively instead of meeting a hard edge. With no session it's empty.
            .safeAreaBar(edge: .top, spacing: 0) {
                if let state = controller.state, !state.isFinished {
                    ActiveSessionCard(state: state)
                        .matchedTransitionSource(id: FocusTransition.sourceID, in: focusTransition ?? fallbackNamespace)
                        .padding(.horizontal, HomeMetrics.margin)
                        .padding(.top, 4)
                        .padding(.bottom, 18)
                        .readableWidth(HomeMetrics.maxWidth)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .top)),
                            removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .top))))
                }
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.5, bounce: 0.12), value: controller.hasActiveSession)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Timers")
            // Idle: a large title that collapses as you scroll. With a session pinned, the card
            // is the hero, so the title sits inline above it from the start (a large title
            // would scroll under the card's soft edge and blur).
            .navigationBarTitleDisplayMode(controller.hasActiveSession ? .inline : .large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New timer", systemImage: "plus") { editor = .new }
                }
            }
            .sheet(isPresented: $editingQuickStarts) {
                QuickStartEditor()
            }
            .sheet(item: $editor) { route in
                switch route {
                case .new: NewTimerSheet(preset: nil, initialLabel: model.pendingNewTimerLabel ?? "")
                        .presentationSizing(.page)
                case .edit(let p): NewTimerSheet(preset: p)
                        .presentationSizing(.page)
                }
            }
            .onAppear {
                if model.pendingNewTimerLabel != nil { editor = .new }
                #if DEBUG
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-editQuickStart") { editingQuickStarts = true }
                if let name = model.pendingEditTimerLabel, let p = presets.first(where: { $0.label == name }) {
                    model.pendingEditTimerLabel = nil
                    editor = .edit(p)
                }
                // Screenshot helper: -timersScroll scrolls "Your timers" up under the card.
                if args.contains("-timersScroll") {
                    Task {
                        try? await Task.sleep(for: .milliseconds(600))
                        scrollPosition.scrollTo(y: 230)
                    }
                }
                #endif
            }
            .confirmationDialog("Delete this session?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                                titleVisibility: .visible, presenting: confirmDelete) { r in
                Button("Delete Session", role: .destructive) {
                    withAnimation(.snappy) { model.delete(r) }
                }
            } message: { _ in
                Text("It’s removed from your log, Insights and learning. A calendar event already saved stays in your calendar.")
            }
            .onChange(of: model.pendingNewTimerLabel) { _, label in
                if label != nil, editor == nil { editor = .new }
            }
            .onChange(of: editor == nil) { _, closed in
                if closed { model.pendingNewTimerLabel = nil }
            }
        }
    }

    private var quickRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Quick start").font(.headline)
                Spacer()
                Button("Edit") { editingQuickStarts = true }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityLabel("Edit Quick start")
                    .accessibilityIdentifier("quickStart.edit")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(model.quickStarts.entries) { entry in
                        QuickCircle(title: entry.minutes.map { "\($0)" } ?? "∞",
                                    subtitle: entry.label.isEmpty ? (entry.minutes == nil ? "open" : "min") : entry.label,
                                    color: Palette.color(entry.hueIndex)) {
                            request(StartRequest(label: entry.label, minutes: entry.minutes.map(Double.init), hueIndex: entry.hueIndex,
                                                 symbol: entry.symbol, categoryID: entry.categoryID), source: "quick.\(entry.id)")
                        }
                        .replaceDialog($pendingReplace, source: "quick.\(entry.id)")
                        .accessibilityLabel(entry.minutes.map { "Start \(entry.label.isEmpty ? "" : entry.label + ", ")\($0) minute timer" }
                                            ?? "Start \(entry.label.isEmpty ? "" : entry.label + ", ")open-ended timer")
                        .contextMenu {
                            Button("Edit Quick start", systemImage: "slider.horizontal.3") { editingQuickStarts = true }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            }
    }

    private var recents: [FocusSessionRecord] {
        var seen = Set<String>()
        var out: [FocusSessionRecord] = []
        for r in records {
            let key = r.labelKey
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            out.append(r)
            if out.count == 5 { break }
        }
        return out
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
    }

    private func start(_ preset: TimerPreset) {
        request(StartRequest(card: preset), source: "card.\(preset.id)", preset: preset)
    }

    /// Starts at once, or asks first (anchored to `source`) if a timer is running.
    private func request(_ r: StartRequest, source: String, preset: TimerPreset? = nil) {
        if let prompt = model.requestStart(r, preset: preset) {
            pendingReplace = PendingReplace(source: source, request: r, prompt: prompt, preset: preset)
        }
    }

    @Namespace private var fallbackNamespace
}

/// One set of margins for the Timers screen: the pinned card, section headers and content
/// share them on every width.
enum HomeMetrics {
    static let margin: CGFloat = 16
    static let maxWidth: CGFloat = 1000
}

enum EditorRoute: Identifiable {
    case new
    case edit(TimerPreset)
    var id: String {
        switch self {
        case .new: "new"
        case .edit(let p): p.id.uuidString
        }
    }
}

// MARK: - Cards

struct JustFiveCard: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                SymbolBadge(symbol: "leaf.fill", color: Palette.color(7), size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Just 5 minutes")
                        .font(.title3.weight(.semibold))
                }
                Spacer()
                Image(systemName: "play.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Palette.color(7).gradient))
            }
            .padding(18)
            .background(HueCardBackground(color: Palette.color(7)))
        }
        .buttonStyle(.plain)
        .cardHover()
        .accessibilityLabel("Just 5 minutes. Start a five minute timer.")
    }
}

struct QuickCircle: View {
    let title: String
    let subtitle: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(title)
                    .font(.system(.title2, design: .rounded, weight: .semibold).monospacedDigit())
                Text(subtitle)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 6)
            }
            .foregroundStyle(color)
            .frame(width: 62, height: 62)
            .background(Circle().fill(color.opacity(0.15)))
            .overlay(Circle().strokeBorder(color.opacity(0.35), lineWidth: 1))
            .contentShape(.hoverEffect, .circle)
            .hoverEffect(.lift)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .light), trigger: title)
    }
}

struct PresetCard: View {
    let preset: TimerPreset
    let start: () -> Void

    var body: some View {
        let color = Palette.color(preset.hueIndex)
        Button(action: start) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    SymbolBadge(symbol: preset.symbol, color: color, size: 38)
                    Spacer()
                    Image(systemName: "play.circle.fill")
                        .font(.title)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, color)
                }
                Spacer(minLength: 0)
                Text(preset.minutes > 0 ? "\(preset.minutes) min" : "Count up")
                    .font(.system(.title2, design: .rounded, weight: .semibold))
                    .foregroundStyle(color)
                HStack(spacing: 4) {
                    Text(preset.label.isEmpty ? "Timer" : preset.label)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if preset.isPrivate { PrivateGlyph() }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
            .background(HueCardBackground(color: color))
        }
        .buttonStyle(.plain)
        .cardHover()
        .accessibilityLabel("\(preset.label), \(preset.minutes > 0 ? "\(preset.minutes) minutes" : "count up")")
        .accessibilityHint("Starts this timer")
    }
}

struct NewTimerTile: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.title2.weight(.semibold))
                Text("New timer")
                    .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 132)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(.tertiary)
            )
        }
        .buttonStyle(.plain)
        .cardHover()
    }
}

struct RecentRow: View {
    let record: FocusSessionRecord
    let restart: () -> Void
    let openSummary: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            SymbolBadge(symbol: record.symbol, color: Palette.color(record.hueIndex), size: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(record.label).font(.body).lineLimit(1)
                    if record.isPrivate { PrivateGlyph() }
                }
                Text([record.categoryName, "\(Format.human(record.focusedSeconds))", record.finishedAt.formatted(.relative(presentation: .named))]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: restart) {
                Image(systemName: "play.fill")
                    .foregroundStyle(Palette.color(record.hueIndex))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Palette.color(record.hueIndex).opacity(0.15)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start \(record.label) again")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(.rect)
        .hoverEffect(.highlight)
        .onTapGesture(perform: openSummary)
    }
}

/// A soft daily goal. Never shows what's "missing" in red, never mentions streaks.
struct DailyTargetCard: View {
    let focusedSeconds: Double
    let targetMinutes: Int

    private var fraction: Double { min(1, focusedSeconds / Double(max(1, targetMinutes) * 60)) }
    private var met: Bool { focusedSeconds >= Double(targetMinutes * 60) }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.teal.opacity(0.18), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: max(0.001, fraction))
                    .stroke(Color.teal.gradient, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: met ? "checkmark" : "sun.horizon")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.teal)
            }
            .frame(width: 44, height: 44)
            .animation(.easeInOut(duration: 0.6), value: fraction)
            VStack(alignment: .leading, spacing: 2) {
                Text("Today").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                Text("\(Format.human(focusedSeconds)) of \(Format.humanMinutes(Double(targetMinutes)))")
                    .font(.headline)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(HueCardBackground(color: .teal))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Today, \(Format.human(focusedSeconds)) of a \(targetMinutes) minute target")
    }
}
