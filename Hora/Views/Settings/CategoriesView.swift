import SwiftData
import SwiftUI

/// Settings → Categories: name what each colour means.
struct CategoriesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var all: [Category]
    @State private var editing: Category?
    @State private var deleting: Category?

    private var active: [Category] { all.filter { !$0.isArchived } }
    private var archived: [Category] { all.filter(\.isArchived) }

    var body: some View {
        List {
            Section {
                ForEach(active) { c in
                    row(c)
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = c }
                            Button("Archive", systemImage: "archivebox") { c.isArchived = true; try? context.save() }
                                .tint(.gray)
                        }
                }
                .onMove { from, to in
                    var ordered = active
                    ordered.move(fromOffsets: from, toOffset: to)
                    for (i, c) in ordered.enumerated() { c.sortOrder = i }
                    try? context.save()
                }
            }
            if !archived.isEmpty {
                Section("Archived") {
                    ForEach(archived) { c in
                        row(c)
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) { deleting = c }
                                Button("Restore", systemImage: "arrow.uturn.backward") { c.isArchived = false; try? context.save() }
                                    .tint(.green)
                            }
                    }
                }
            }
        }
        .frame(maxWidth: 700)
        .frame(maxWidth: .infinity)
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Categories")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add", systemImage: "plus") {
                    let used = Set(all.map(\.hueIndex))
                    let hue = Palette.hues.map(\.id).first { !used.contains($0) } ?? 0
                    editing = model.createCategory(name: "New category", hueIndex: hue)
                }
                .accessibilityIdentifier("categories.add")
            }
        }
        .sheet(item: $editing) { CategoryEditor(category: $0) }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete category", role: .destructive) {
                if let c = deleting { model.deleteCategory(c) }
                deleting = nil
            }
        } message: {
            Text("Sessions keep their history.")
        }
    }

    private func row(_ c: Category) -> some View {
        Button {
            editing = c
        } label: {
            HStack(spacing: 12) {
                SymbolBadge(symbol: c.symbol, color: Palette.color(c.hueIndex), size: 34)
                Text(c.name).foregroundStyle(.primary)
                Spacer()
                if !c.autoSavesToCalendar {
                    Image(systemName: "calendar.badge.minus").foregroundStyle(.tertiary).accessibilityLabel("Not saved to calendar")
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("categoryRow.\(c.name)")
    }
}

private struct CategoryEditor: View {
    @Bindable var category: Category
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var model

    /// The per-category calendar lives in a device-local side table, not on the synced model.
    private var categoryCalendar: Binding<StoredCalendar?> {
        let id = category.id
        return Binding(get: { model.calendarPrefs.perCategory[id] }, set: { model.calendarPrefs.perCategory[id] = $0 })
    }
    @Environment(\.dismiss) private var dismiss

    private let symbols = ["briefcase.fill", "graduationcap.fill", "person.fill", "leaf.fill", "house.fill", "heart.fill",
                           "figure.run", "paintbrush.fill", "book.fill", "laptopcomputer", "cart.fill", "music.note",
                           "hammer.fill", "sparkles", "flame.fill", "circle.fill"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Name", text: $category.name)
                        .accessibilityIdentifier("category.name")
                }
                Section("Colour") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 12) {
                        ForEach(Palette.hues) { hue in
                            Circle()
                                .fill(hue.color.gradient)
                                .frame(width: 36, height: 36)
                                .overlay(Circle().strokeBorder(.primary.opacity(category.hueIndex == hue.id ? 0.8 : 0), lineWidth: 2).padding(-4))
                                .padding(4)
                                .onTapGesture { category.hueIndex = hue.id }
                                .accessibilityLabel(hue.name)
                                .accessibilityAddTraits(category.hueIndex == hue.id ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                }
                Section("Symbol") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 10) {
                        ForEach(symbols, id: \.self) { s in
                            Image(systemName: s)
                                .frame(width: 40, height: 40)
                                .foregroundStyle(category.symbol == s ? .white : Palette.color(category.hueIndex))
                                .background(Circle().fill(category.symbol == s ? AnyShapeStyle(Palette.color(category.hueIndex).gradient) : AnyShapeStyle(Palette.color(category.hueIndex).opacity(0.12))))
                                .onTapGesture { category.symbol = s }
                                .accessibilityLabel(s.replacingOccurrences(of: ".", with: " "))
                        }
                    }
                }
                Section {
                    Toggle("Calendar auto-save", isOn: $category.autoSavesToCalendar)
                    if category.autoSavesToCalendar {
                        CalendarChoiceRow(title: "Calendar", defaultLabel: "Use default", selection: categoryCalendar)
                    }
                }
            }
            .navigationTitle(category.name.isEmpty ? "Category" : category.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        try? context.save()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
