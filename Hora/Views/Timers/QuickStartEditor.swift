import SwiftUI

/// Add, remove, reorder and edit the Quick start chips.
struct QuickStartEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: QuickStartEntry?
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.quickStarts.entries) { entry in
                        Button {
                            editing = entry
                        } label: {
                            HStack(spacing: 12) {
                                Circle().fill(Palette.color(entry.hueIndex).gradient).frame(width: 30, height: 30)
                                    .overlay(Image(systemName: entry.symbol).font(.caption.weight(.bold)).foregroundStyle(.white))
                                Text(entry.title).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .onMove { model.quickStarts.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { model.quickStarts.remove(atOffsets: $0) }

                    Button {
                        let new = QuickStartEntry(minutes: 10, hueIndex: (model.quickStarts.entries.last?.hueIndex ?? 0) + 1)
                        model.quickStarts.add(new)
                        editing = new
                    } label: {
                        Label("Add", systemImage: "plus.circle.fill")
                    }
                    .disabled(!model.quickStarts.canAdd)
                    .accessibilityIdentifier("quickStart.add")
                } header: {
                    Text("\(model.quickStarts.entries.count) of \(QuickStartList.limit)")
                }

                Section {
                    Button("Reset to defaults", role: .destructive) { confirmReset = true }
                }
            }
            .environment(\.editMode, .constant(.active))
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Quick start")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
            .sheet(item: $editing) { entry in
                QuickStartEntryEditor(entry: entry) { model.quickStarts.update($0) }
            }
            .confirmationDialog("Reset Quick start?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { model.quickStarts.reset() }
            }
        }
    }
}

private struct QuickStartEntryEditor: View {
    @State var entry: QuickStartEntry
    let save: (QuickStartEntry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var minutes: Int
    @State private var countUp: Bool

    init(entry: QuickStartEntry, save: @escaping (QuickStartEntry) -> Void) {
        _entry = State(initialValue: entry)
        self.save = save
        _minutes = State(initialValue: entry.minutes ?? 25)
        _countUp = State(initialValue: entry.minutes == nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Count up", isOn: $countUp)
                    if !countUp {
                        Stepper("\(minutes) min", value: $minutes, in: 1...240, step: minutes < 10 ? 1 : 5)
                            .accessibilityIdentifier("quickStart.minutes")
                    }
                }
                Section("Label") {
                    TextField("Optional", text: $entry.label)
                }
                Section("Category") {
                    CategoryPicker(categoryID: $entry.categoryID, hueIndex: $entry.hueIndex)
                }
            }
            .navigationTitle(entry.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        entry.minutes = countUp ? nil : minutes
                        save(entry)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
