import SwiftData
import SwiftUI

/// Colour dot + name chips. Picking a category sets the colour; "None" keeps the current
/// colour, uncategorised. "New…" adds one inline.
struct CategoryPicker: View {
    @Binding var categoryID: UUID?
    @Binding var hueIndex: Int

    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<Category> { !$0.isArchived }, sort: \Category.sortOrder) private var categories: [Category]
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories) { c in
                    chip(c.name, color: Palette.color(c.hueIndex), selected: categoryID == c.id) {
                        categoryID = c.id
                        hueIndex = c.hueIndex
                    }
                    .accessibilityIdentifier("category.\(c.name)")
                }
                chip("None", color: .gray, selected: categoryID == nil) { categoryID = nil }
                    .accessibilityIdentifier("category.none")
                Button {
                    newName = ""
                    naming = true
                } label: {
                    Label("New", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])).foregroundStyle(.tertiary))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("New category")
            }
            .padding(.vertical, 2)
        }
        .onAppear { model.explainers.trigger(.categories) }
        .alert("New category", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Add") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                let used = Set(categories.map(\.hueIndex))
                let hue = Palette.hues.map(\.id).first { !used.contains($0) } ?? hueIndex
                let c = model.createCategory(name: name, hueIndex: hue)
                categoryID = c.id
                hueIndex = c.hueIndex
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func chip(_ title: String, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(color.gradient).frame(width: 12, height: 12)
                Text(title).font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .foregroundStyle(selected ? .white : .primary)
            .background(Capsule().fill(selected ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color.opacity(0.14))))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A compact menu to (re)file a session under a category.
struct CategoryMenu: View {
    let currentID: UUID?
    let fallbackName: String
    let pick: (Category?) -> Void

    @Query(filter: #Predicate<Category> { !$0.isArchived }, sort: \Category.sortOrder) private var categories: [Category]

    private var current: Category? { categories.first { $0.id == currentID } }

    var body: some View {
        Menu {
            ForEach(categories) { c in
                Button {
                    pick(c)
                } label: {
                    Label(c.name, systemImage: c.id == currentID ? "checkmark" : c.symbol)
                }
            }
            Button("None") { pick(nil) }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(current.map { Palette.color($0.hueIndex) } ?? .gray).frame(width: 10, height: 10)
                Text(current?.name ?? (fallbackName.isEmpty ? "No category" : fallbackName))
                    .font(.caption.weight(.semibold))
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(.thinMaterial))
        }
        .accessibilityLabel("Category: \(current?.name ?? "none")")
        .accessibilityIdentifier("categoryMenu")
    }
}
