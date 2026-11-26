import EventKit
import SwiftUI

struct SessionSummaryView: View {
    let recordID: UUID
    let justFinished: Bool

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editor = EventEditorPresenter()
    @State private var confirmDelete = false
    @State private var refresh = 0

    var body: some View {
        NavigationStack {
            Group {
                if let record = model.record(id: recordID), let state = record.state {
                    content(record: record, state: state)
                } else {
                    ContentUnavailableView("Session not found", systemImage: "questionmark.circle")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
                if !justFinished {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .confirmationDialog("Delete this session?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let r = model.record(id: recordID) { model.delete(r) }
                    dismiss()
                }
            } message: {
                Text("It will be removed from your history and insights. Calendar events aren't touched.")
            }
        }
    }

    private func content(record: FocusSessionRecord, state: SessionState) -> some View {
        let end = state.finishedAt ?? record.finishedAt
        let color = Palette.color(state.hueIndex)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(state: state, end: end, color: color)

                Timeline(state: state, color: color)
                    .frame(height: 22)

                stats(state: state, end: end, color: color)

                if state.hasMeaningfulSubtasks { subtasks(state: state, end: end, color: color) }
                if !state.pauses.isEmpty { pauses(record: record, state: state) }
                if !state.notes.isEmpty { notes(state) }

                if justFinished && !record.isBreak {
                    BreakSuggestion {
                        dismiss()
                        // Let the sheet go before the timer screen comes up.
                        Task {
                            try? await Task.sleep(for: .milliseconds(450))
                            model.startBreak()
                        }
                    }
                }

                if !record.isBreak {
                    calendarSection(record: record, state: state, color: color)
                        .id(refresh)
                }
            }
            .padding()
            .readableWidth(640)
        }
        .background(
            LinearGradient(colors: [color.opacity(0.22), Color(.systemGroupedBackground)], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        )
    }

    private func header(state: SessionState, end: Date, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                SymbolBadge(symbol: state.symbol, color: color, size: 44)
                VStack(alignment: .leading) {
                    if justFinished {
                        Text("Session complete").font(.subheadline).foregroundStyle(.secondary)
                    } else if state.isBreakSession {
                        Text("Break · not counted as focus").font(.subheadline).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Text(state.displayLabel).font(.title2.bold())
                        if state.isPrivateSession { PrivateGlyph() }
                    }
                }
            }
            Text("\(state.startedAt.formatted(date: .abbreviated, time: .shortened)) → \(Format.time(end))")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            if !state.isBreakSession, let record = model.record(id: recordID) {
                CategoryMenu(currentID: record.categoryID, fallbackName: record.categoryName) { c in
                    model.setCategory(c, for: record)
                    refresh += 1
                }
                .id(refresh)
            }
        }
    }

    private func stats(state: SessionState, end: Date, color: Color) -> some View {
        let over = state.overtime(at: end)
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            StatTile(title: "Focused", value: Format.human(state.focused(at: end)), symbol: "brain.head.profile", color: color)
            StatTile(title: "Paused", value: Format.human(state.paused(at: end)), symbol: "pause.circle", color: .gray)
            StatTile(title: "Start to finish", value: Format.human(state.wallElapsed(at: end)), symbol: "clock", color: .blue)
            if let planned = state.plannedDuration {
                if over >= 30 {
                    StatTile(title: "Overtime", value: Format.human(over), symbol: "hourglass", color: Palette.overtime)
                } else {
                    StatTile(title: "Planned", value: Format.human(planned), symbol: "target", color: .green)
                }
            } else {
                StatTile(title: "Mode", value: "Open-ended", symbol: "infinity", color: .purple)
            }
        }
    }

    private func subtasks(state: SessionState, end: Date, color: Color) -> some View {
        let total = max(1, state.focused(at: end))
        return card("Subtasks") {
            ForEach(Array(state.subtasks.enumerated()), id: \.element.id) { i, t in
                let f = state.focused(of: t, at: end)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(t.name.isEmpty ? "Part \(i + 1)" : t.name)
                        Spacer()
                        Text(Format.human(f)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    GeometryReader { geo in
                        Capsule().fill(color.gradient)
                            .frame(width: max(4, geo.size.width * f / total))
                    }
                    .frame(height: 6)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func pauses(record: FocusSessionRecord, state: SessionState) -> some View {
        card("Pauses") {
            ForEach(state.pauses) { p in
                HStack {
                    Image(systemName: p.reason?.symbol ?? "pause")
                        .frame(width: 24)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading) {
                        Text("\(Format.time(p.start)) · \(Format.human((p.end ?? p.start).timeIntervalSince(p.start)))")
                            .monospacedDigit()
                    }
                    Spacer()
                    Menu {
                        ForEach(PauseReason.allCases) { r in
                            Button(r.title, systemImage: r.symbol) { setReason(r, pause: p.id, record: record) }
                        }
                        Button("No reason") { setReason(nil, pause: p.id, record: record) }
                    } label: {
                        Text(p.reason?.title ?? "Add reason")
                            .font(.subheadline)
                            .foregroundStyle(p.reason == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func notes(_ state: SessionState) -> some View {
        card("Parking lot") {
            ForEach(state.notes) { n in
                HStack(alignment: .top) {
                    Image(systemName: "tray.and.arrow.down").foregroundStyle(.secondary)
                    Text(n.text)
                    Spacer()
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private func calendarSection(record: FocusSessionRecord, state: SessionState, color: Color) -> some View {
        if record.savedToCalendar {
            Label(model.savedCalendarTitle(for: record).map { "Saved to \($0)" } ?? "Saved to Calendar", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(.green)
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        } else {
            VStack(spacing: 8) {
                Button {
                    // Pre-set to the resolved calendar; the editor still lets them pick another.
                    let target = model.resolveCalendar(categoryID: record.categoryID).calendar
                    editor.present(event: model.calendar.makeEvent(for: state, category: record.categoryName, calendar: target), store: model.calendar.store) { saved, identifier, calendarTitle in
                        if saved, let r = model.record(id: recordID) {
                            model.markSaved(r, identifier: identifier, calendarTitle: calendarTitle)
                            refresh += 1
                        }
                    }
                } label: {
                    Label("Save to Calendar", systemImage: "calendar.badge.plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(color)
            }
        }
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 6) { content() }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        }
    }

    private func setReason(_ reason: PauseReason?, pause: UUID, record: FocusSessionRecord) {
        guard var s = record.state else { return }
        s.setPauseReason(reason, pauseID: pause)
        model.update(record, with: s)
        refresh += 1
    }
}

struct StatTile: View {
    let title: String
    let value: String
    let symbol: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.medium))
                .foregroundStyle(color)
            Text(value)
                .font(.system(.title3, design: .rounded, weight: .semibold))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

/// Run/pause segments laid out across the wall-clock span of the session.
struct Timeline: View {
    let state: SessionState
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let end = state.finishedAt ?? state.lastEventDate
            let span = max(1, end.timeIntervalSince(state.startedAt))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.gray.opacity(0.25))
                ForEach(Array(state.runs.enumerated()), id: \.offset) { _, run in
                    let s = run.start.timeIntervalSince(state.startedAt) / span
                    let e = (run.end ?? end).timeIntervalSince(state.startedAt) / span
                    Rectangle()
                        .fill(color.gradient)
                        .frame(width: max(2, geo.size.width * (e - s)))
                        .offset(x: geo.size.width * s)
                }
            }
            .clipShape(Capsule())
        }
        .accessibilityElement()
        .accessibilityLabel("Timeline: \(state.runs.count) focus stretches, \(state.pauses.count) pauses")
    }
}

/// A low-pressure offer after a focus session. One tap starts a short break timer that is
/// logged separately and never counted as focus.
struct BreakSuggestion: View {
    let start: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            SymbolBadge(symbol: "cup.and.saucer.fill", color: .teal, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("Take a 5-minute break?").font(.headline)
            }
            Spacer(minLength: 0)
            Button("Start", action: start)
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .accessibilityLabel("Take a 5-minute break")
        }
        .padding(14)
        .background(HueCardBackground(color: .teal))
    }
}
