import SwiftUI
import SwiftData
import SliceCore

struct LogTableView: View {
    let onJumpToDay: (DayKey) -> Void

    @Environment(SliceStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Query(sort: \SliceCategory.sortOrder) private var categories: [SliceCategory]
    @Query private var entries: [TimeEntry]

    @State private var searchText = ""
    @State private var selectedCategoryID: UUID? = nil
    @State private var rangeDays: Int = 30 // 7, 30, 0 (All)
    @State private var selection = Set<UUID>()
    @State private var editingEntry: TimeEntry?

    private var filteredEntries: [TimeEntry] {
        let today = settings.currentLogicalSlot().dayKey
        let minDay: DayKey? = rangeDays > 0 ? today.addingDays(-(rangeDays - 1)) : nil
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return entries.filter { entry in
            if let minDay, let dk = entry.parsedDayKey, dk < minDay {
                return false
            }
            if let cid = selectedCategoryID, entry.category?.id != cid {
                return false
            }
            if !query.isEmpty {
                let noteMatch = entry.note.lowercased().contains(query)
                let catMatch = entry.category?.name.lowercased().contains(query) ?? false
                let dateMatch = entry.dayKey.contains(query)
                if !noteMatch && !catMatch && !dateMatch { return false }
            }
            return true
        }
        .sorted { a, b in
            if a.dayKey != b.dayKey { return a.dayKey > b.dayKey }
            return a.startMinute > b.startMinute
        }
    }

    private var totalMinutes: Int {
        filteredEntries.reduce(0) { $0 + $1.durationMinutes }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Divider()

            if filteredEntries.isEmpty {
                ContentUnavailableView(
                    "No Matching Entries",
                    systemImage: "magnifyingglass",
                    description: Text("Try clearing the search query or widening the date range.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(filteredEntries, selection: $selection) {
                    TableColumn("Date") { entry in
                        Text(entry.parsedDayKey?.formattedMedium ?? entry.dayKey)
                            .monospacedDigit()
                    }
                    .width(min: 110, ideal: 125)

                    TableColumn("Time") { entry in
                        Text(TimeSlotMath.formatRange(startMinute: entry.startMinute, durationMinutes: entry.durationMinutes))
                            .font(.system(.body, design: .monospaced))
                    }
                    .width(min: 120, ideal: 145)

                    TableColumn("Duration") { entry in
                        Text("\(entry.durationMinutes) min")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(min: 65, ideal: 80)

                    TableColumn("Category") { entry in
                        if let cat = entry.category {
                            CategoryPill(name: cat.name, colorHex: cat.colorHex, isCompact: true)
                        } else {
                            Text("Uncategorized")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .width(min: 110, ideal: 130)

                    TableColumn("Note") { entry in
                        Text(entry.note)
                            .lineLimit(1)
                    }
                    .width(min: 160, ideal: 320)
                }
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if let firstID = ids.first,
                       let entry = filteredEntries.first(where: { $0.id == firstID }) {
                        Button("Jump to Week Grid") {
                            if let dk = entry.parsedDayKey {
                                onJumpToDay(dk)
                            }
                        }
                        Button("Edit...") {
                            editingEntry = entry
                        }
                        Divider()
                    }
                    Button("Delete", role: .destructive) {
                        let addresses = ids.compactMap { id -> SlotAddress? in
                            guard let entry = entries.first(where: { $0.id == id }),
                                  let dk = entry.parsedDayKey else { return nil }
                            return SlotAddress(dayKey: dk, startMinute: entry.startMinute)
                        }
                        store.clearSlots(addresses, actionName: addresses.count == 1 ? "Delete Entry" : "Delete Entries")
                        selection.removeAll()
                    }
                } primaryAction: { ids in
                    if let firstID = ids.first,
                       let entry = filteredEntries.first(where: { $0.id == firstID }) {
                        editingEntry = entry
                    }
                }
                .onDeleteCommand {
                    guard !(NSApp.keyWindow?.firstResponder is NSTextView),
                          !selection.isEmpty else { return }
                    let addresses = selection.compactMap { id -> SlotAddress? in
                        guard let entry = entries.first(where: { $0.id == id }),
                              let dk = entry.parsedDayKey else { return nil }
                        return SlotAddress(dayKey: dk, startMinute: entry.startMinute)
                    }
                    store.clearSlots(addresses, actionName: addresses.count == 1 ? "Delete Entry" : "Delete Entries")
                    selection.removeAll()
                }
            }
        }
        .sheet(item: $editingEntry) { entry in
            EditEntrySheet(
                entry: entry,
                categories: categories.filter { !$0.isArchived || $0.id == entry.category?.id }
            ) { newCategory, newNote in
                store.updateEntry(entry, category: newCategory, note: newNote)
            }
        }
    }

    private var filterBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search notes, categories, or dates...", text: $searchText)
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: 320)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))

            Picker("Category", selection: $selectedCategoryID) {
                Text("All Categories").tag(UUID?.none)
                Divider()
                ForEach(categories) { cat in
                    Text(cat.name).tag(Optional(cat.id))
                }
            }
            .frame(width: 170)

            Picker("Range", selection: $rangeDays) {
                Text("7D").tag(7)
                Text("30D").tag(30)
                Text("All").tag(0)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 150)

            Spacer()

            Text("\(filteredEntries.count) slots · \(TimeSlotMath.formatDuration(minutes: totalMinutes))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct EditEntrySheet: View {
    let entry: TimeEntry
    let categories: [SliceCategory]
    let onSave: (SliceCategory?, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedCategoryID: UUID?
    @State private var note: String

    init(entry: TimeEntry, categories: [SliceCategory], onSave: @escaping (SliceCategory?, String) -> Void) {
        self.entry = entry
        self.categories = categories
        self.onSave = onSave
        _selectedCategoryID = State(initialValue: entry.category?.id)
        _note = State(initialValue: entry.note)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Entry")
                .font(.title2.bold())
            Text("\(entry.parsedDayKey?.formattedLong ?? entry.dayKey) · \(TimeSlotMath.formatRange(startMinute: entry.startMinute, durationMinutes: entry.durationMinutes))")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Form {
                Picker("Category", selection: $selectedCategoryID) {
                    Text("None").tag(UUID?.none)
                    ForEach(categories) { cat in
                        Text(cat.name).tag(Optional(cat.id))
                    }
                }
                TextField("Note", text: $note)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    let cat = categories.first(where: { $0.id == selectedCategoryID })
                    onSave(cat, note)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}
