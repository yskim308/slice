import SwiftUI
import SwiftData
import SliceCore

struct CategoriesView: View {
    @Environment(SliceStore.self) private var store
    @Query(sort: \SliceCategory.sortOrder) private var categories: [SliceCategory]
    @Query private var entries: [TimeEntry]

    @State private var editingCategory: SliceCategory?
    @State private var showingNewSheet = false
    @State private var categoryToDelete: SliceCategory?

    private var activeCategories: [SliceCategory] {
        categories.filter { !$0.isArchived }
    }

    private var archivedCategories: [SliceCategory] {
        categories.filter { $0.isArchived }
    }

    private var minutesByCategory: [UUID: Int] {
        var totals: [UUID: Int] = [:]
        for entry in entries {
            if let cid = entry.category?.id {
                totals[cid, default: 0] += entry.durationMinutes
            }
        }
        return totals
    }

    private var countByCategory: [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for entry in entries {
            if let cid = entry.category?.id {
                counts[cid, default: 0] += 1
            }
        }
        return counts
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Categories")
                            .font(.largeTitle.bold())
                        Text("Add, recolor, reorder, or archive categories — every grid, chart, and shortcut updates automatically.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        showingNewSheet = true
                    } label: {
                        Label("New Category", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("Active (\(activeCategories.count))")
                        .font(.headline)
                        .foregroundStyle(.secondary)

                    if activeCategories.isEmpty {
                        ContentUnavailableView(
                            "No Active Categories",
                            systemImage: "tag",
                            description: Text("Create a category to start logging your time slices.")
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
                    } else {
                        VStack(spacing: 8) {
                            ForEach(Array(activeCategories.enumerated()), id: \.element.id) { index, category in
                                categoryRow(
                                    category: category,
                                    canMoveUp: index > 0,
                                    canMoveDown: index < activeCategories.count - 1
                                )
                            }
                        }
                    }
                }

                if !archivedCategories.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Archived (\(archivedCategories.count))")
                            .font(.headline)
                            .foregroundStyle(.secondary)

                        VStack(spacing: 8) {
                            ForEach(archivedCategories) { category in
                                categoryRow(category: category, canMoveUp: false, canMoveDown: false)
                                    .opacity(0.75)
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .sheet(isPresented: $showingNewSheet) {
            CategoryEditorSheet(existing: nil) { name, hex, key, examples in
                _ = store.addCategory(name: name, colorHex: hex, shortcutKey: key, examples: examples)
            }
        }
        .sheet(item: $editingCategory) { category in
            CategoryEditorSheet(existing: category) { name, hex, key, examples in
                store.updateCategory(category, name: name, colorHex: hex, shortcutKey: key, examples: examples)
            }
        }
        .alert("Delete Category?", isPresented: Binding(
            get: { categoryToDelete != nil },
            set: { if !$0 { categoryToDelete = nil } }
        )) {
            Button("Cancel", role: .cancel) { categoryToDelete = nil }
            Button("Delete", role: .destructive) {
                if let target = categoryToDelete {
                    store.deleteCategory(target)
                }
                categoryToDelete = nil
            }
        } message: {
            if let target = categoryToDelete {
                let count = countByCategory[target.id] ?? 0
                Text("Entries using \"\(target.name)\" (\(count) slots) will become uncategorized. Consider archiving instead to preserve history.")
            }
        }
    }

    private func categoryRow(
        category: SliceCategory,
        canMoveUp: Bool,
        canMoveDown: Bool
    ) -> some View {
        let mins = minutesByCategory[category.id] ?? 0
        let count = countByCategory[category.id] ?? 0

        return HStack(spacing: 14) {
            CategoryPill(
                name: category.name,
                colorHex: category.colorHex,
                shortcutKey: category.shortcutKey
            )
            .frame(minWidth: 130, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                if !category.examples.isEmpty {
                    Text(category.examples)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("No example activities")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                Text("\(category.colorHex.uppercased()) · \(count) slots · \(TimeSlotMath.formatDuration(minutes: mins))")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }

            Spacer()

            if !category.isArchived {
                HStack(spacing: 2) {
                    Button {
                        store.moveCategory(category, direction: -1, allSorted: categories)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(!canMoveUp)
                    .buttonStyle(.borderless)
                    .help("Move up")

                    Button {
                        store.moveCategory(category, direction: 1, allSorted: categories)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(!canMoveDown)
                    .buttonStyle(.borderless)
                    .help("Move down")
                }
            }

            Button("Edit") {
                editingCategory = category
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button(category.isArchived ? "Restore" : "Archive") {
                store.toggleArchive(category)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button(role: .destructive) {
                categoryToDelete = category
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete category")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

private struct CategoryEditorSheet: View {
    let existing: SliceCategory?
    let onSave: (String, String, String?, String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var colorHex: String
    @State private var pickedColor: Color
    @State private var shortcutKey: String
    @State private var examples: String

    init(existing: SliceCategory?, onSave: @escaping (String, String, String?, String) -> Void) {
        self.existing = existing
        self.onSave = onSave
        let initialHex = existing?.colorHex ?? RGBAColor.pastelPresets[4]
        _name = State(initialValue: existing?.name ?? "")
        _colorHex = State(initialValue: initialHex)
        _pickedColor = State(initialValue: Color(hex: initialHex))
        _shortcutKey = State(initialValue: existing?.shortcutKey ?? "")
        _examples = State(initialValue: existing?.examples ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(existing == nil ? "New Category" : "Edit Category")
                .font(.title2.bold())

            HStack {
                Text("Preview")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                CategoryPill(
                    name: name.isEmpty ? "Category" : name,
                    colorHex: colorHex,
                    shortcutKey: shortcutKey.isEmpty ? nil : shortcutKey
                )
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))

            Form {
                TextField("Name", text: $name)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Color")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 8), count: 5), spacing: 8) {
                        ForEach(RGBAColor.pastelPresets, id: \.self) { hex in
                            Button {
                                colorHex = hex
                                pickedColor = Color(hex: hex)
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(Color(hex: hex))
                                        .frame(width: 26, height: 26)
                                    if colorHex.uppercased() == hex.uppercased() {
                                        Circle()
                                            .strokeBorder(Color.accentColor, lineWidth: 2.5)
                                            .frame(width: 28, height: 28)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack {
                        ColorPicker("Custom", selection: $pickedColor, supportsOpacity: false)
                            .onChange(of: pickedColor) { _, newColor in
                                if let hex = Self.hexString(from: newColor) {
                                    colorHex = hex
                                }
                            }
                        Spacer()
                        TextField("#RRGGBB", text: $colorHex)
                            .frame(width: 90)
                            .font(.system(.body, design: .monospaced))
                    }
                }

                Picker("Shortcut key", selection: $shortcutKey) {
                    Text("None").tag("")
                    ForEach(1...9, id: \.self) { num in
                        Text("\(num)").tag(String(num))
                    }
                }

                TextField("Example activities (comma-separated)", text: $examples)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(name, colorHex, shortcutKey.isEmpty ? nil : shortcutKey, examples)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private static func hexString(from color: Color) -> String? {
        guard let nsColor = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return RGBAColor(
            red: Double(nsColor.redComponent),
            green: Double(nsColor.greenComponent),
            blue: Double(nsColor.blueComponent)
        ).hexString
    }
}
