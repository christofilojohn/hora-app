import SwiftUI

/// A "Calendar" row: shows the chosen calendar (colour dot + name), "Default", or that the
/// chosen one is gone. Tapping it asks for the calendar list only when needed, then opens
/// the picker.
struct CalendarChoiceRow: View {
    let title: String
    let defaultLabel: String
    @Binding var selection: StoredCalendar?

    @Environment(AppModel.self) private var model
    @State private var picking = false

    var body: some View {
        Button {
            model.chooseCalendar { picking = true }
        } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    if let c = selection, model.calendar.isUsable(c.identifier) {
                        Circle().fill(Color(hex: c.colorHex)).frame(width: 10, height: 10)
                        Text(c.title)
                    } else if selection != nil {
                        Text("\(defaultLabel) (previous calendar unavailable)")
                    } else {
                        Text(defaultLabel)
                    }
                }
                .foregroundStyle(.secondary)
                .lineLimit(1)
            } label: {
                Label(title, systemImage: "calendar")
                    .foregroundStyle(.primary)
            }
        }
        .tint(.primary)
        .accessibilityIdentifier("calendarRow.\(title)")
        .sheet(isPresented: $picking) {
            CalendarPickerSheet(defaultLabel: defaultLabel, selection: $selection)
        }
    }
}

/// Writable calendars only, grouped by account.
struct CalendarPickerSheet: View {
    let defaultLabel: String
    @Binding var selection: StoredCalendar?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let options = model.calendar.writableCalendars()
        let groups = Dictionary(grouping: options, by: \.source).sorted { $0.key < $1.key }
        NavigationStack {
            List {
                Section {
                    row(title: defaultLabel, color: nil, selected: selection == nil) { selection = nil }
                }
                ForEach(groups, id: \.key) { source, items in
                    Section(source) {
                        ForEach(items) { o in
                            row(title: o.stored.title, color: Color(hex: o.stored.colorHex), selected: selection?.identifier == o.id) {
                                selection = o.stored
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(title: String, color: Color?, selected: Bool, pick: @escaping () -> Void) -> some View {
        Button {
            pick()
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Circle().fill(color ?? .clear).frame(width: 12, height: 12)
                    .overlay(Circle().strokeBorder(color == nil ? Color.secondary : .clear, lineWidth: 1))
                Text(title).foregroundStyle(.primary)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("calendarOption.\(title)")
    }
}

extension Color {
    /// "#RRGGBB"; grey if unreadable.
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { self = .gray; return }
        self = Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
