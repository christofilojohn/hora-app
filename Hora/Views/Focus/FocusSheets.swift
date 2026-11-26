import SwiftUI

enum TextEditRoute: Identifiable {
    case label(String)
    case subtask(UUID, String)

    var id: String {
        switch self {
        case .label: "label"
        case .subtask(let id, _): id.uuidString
        }
    }
}

/// Small sheet to edit the session label or a subtask name, by typing or dictation.
struct TextEditSheet: View {
    let route: TextEditRoute
    @Environment(SessionController.self) private var controller
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    TextField(placeholder, text: $text)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(save)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
                    MicButton(text: $text, tint: tint, size: 44)
                }
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).fontWeight(.semibold) }
            }
        }
        .presentationDetents([.height(180)])
        .onAppear {
            switch route {
            case .label(let s): text = s
            case .subtask(_, let s): text = s
            }
            focused = true
        }
    }

    private var tint: Color { Palette.color(controller.state?.hueIndex ?? 0) }

    private var title: String {
        if case .label = route { return "What's this for?" }
        return "Name subtask"
    }

    private var placeholder: String {
        if case .label = route { return "e.g. Write intro" }
        return "e.g. Outline"
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch route {
        case .label: controller.setLabel(trimmed)
        case .subtask(let id, _): controller.renameSubtask(id, to: trimmed)
        }
        dismiss()
    }
}

/// Jot a stray thought down without leaving the timer. Notes are kept with the session.
struct ParkingLotSheet: View {
    @Environment(SessionController.self) private var controller
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        TextField("Park a thought…", text: $draft, axis: .vertical)
                            .accessibilityIdentifier("parkingField")
                            .focused($focused)
                            .submitLabel(.done)
                            .onSubmit(add)
                        MicButton(text: $draft, tint: tint, size: 40)
                        Button("Add", systemImage: "arrow.up.circle.fill", action: add)
                            .labelStyle(.iconOnly)
                            .font(.title2)
                            .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                if let notes = controller.state?.notes, !notes.isEmpty {
                    Section("Parked") {
                        ForEach(notes.reversed()) { note in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.text)
                                Text(Format.time(note.createdAt)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { offsets in
                            let reversed = Array(notes.reversed())
                            for i in offsets { controller.removeNote(reversed[i].id) }
                        }
                    }
                }
            }
            .navigationTitle("Parking lot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { add(); dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            focused = true
            model.explainers.trigger(.parkingLot)
        }
    }

    private var tint: Color { Palette.color(controller.state?.hueIndex ?? 0) }

    private func add() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        controller.addNote(t)
        draft = ""
        Haptics.tap()
    }
}

/// The parking lot inline, for focus layouts with room to spare (iPad-sized panes).
struct ParkingLotPanel: View {
    static let scrollID = "parkingLotPanel"

    let state: SessionState
    let color: Color
    /// Mirrors whether its field is being typed in (Focus makes room for the keyboard then).
    @Binding var isEditing: Bool
    @Environment(SessionController.self) private var controller
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "tray.and.arrow.down")
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                TextField("Park a thought…", text: $draft)
                    .focused($fieldFocused)
                    .submitLabel(.done)
                    .onSubmit(add)
                    .accessibilityIdentifier("parkingPanelField")
                MicButton(text: $draft, tint: color, size: 36)
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            ForEach(state.notes.reversed()) { note in
                Divider().padding(.leading, 16)
                HStack(alignment: .firstTextBaseline) {
                    Text(note.text)
                    Spacer(minLength: 8)
                    Text(Format.time(note.createdAt))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(.rect)
                .contextMenu {
                    Button("Delete", systemImage: "trash", role: .destructive) { controller.removeNote(note.id) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: 18))
        .animation(.snappy, value: state.notes.count)
        .id(Self.scrollID)
        .onChange(of: fieldFocused) { _, focused in isEditing = focused }
        .onDisappear { isEditing = false }
    }

    private func add() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        controller.addNote(t)
        draft = ""
        Haptics.tap()
        model.explainers.trigger(.parkingLot)
    }
}
