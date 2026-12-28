import Foundation
import Observation
import SwiftData
import SliceCore

@MainActor
@Observable
final class SliceStore {
    let modelContext: ModelContext
    private var undoStack = SlotUndoStack()

    /// Incremented on every persisted save so lightweight observers (like the menu bar label) can refresh without full-table `@Query`s.
    private(set) var revision: Int = 0

    var canUndo: Bool { undoStack.canUndo }
    var canRedo: Bool { undoStack.canRedo }
    var undoActionName: String? { undoStack.undoActionName }
    var redoActionName: String? { undoStack.redoActionName }

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func seedDefaultCategoriesIfNeeded() {
        guard ((try? modelContext.fetchCount(FetchDescriptor<SliceCategory>())) ?? 0) == 0 else { return }
        let defaults: [(name: String, hex: String, key: String)] = [
            ("Good", "#BBF7D0", "1"), ("Bad", "#FECACA", "2"),
            ("Neutral", "#BFDBFE", "3"), ("Social", "#FFE599", "4")
        ]
        for (idx, item) in defaults.enumerated() {
            modelContext.insert(SliceCategory(name: item.name, colorHex: item.hex, sortOrder: idx, shortcutKey: item.key))
        }
        save()
    }

    func save() {
        do {
            try modelContext.save()
            revision &+= 1
        } catch {
            print("[SliceStore] Save error: \(error)")
        }
    }

    static func snapshots(categories: [SliceCategory], entries: [TimeEntry]) -> (categories: [CategorySnapshot], entries: [EntrySnapshot]) {
        (categories.map(\.snapshot), entries.compactMap(\.snapshot))
    }

    // MARK: - Entry Queries & Mutations

    func hasEntry(overlapping address: SlotAddress, durationMinutes: Int) -> Bool {
        let dk = address.dayKey.rawValue
        let entries = (try? modelContext.fetch(FetchDescriptor<TimeEntry>(predicate: #Predicate { $0.dayKey == dk }))) ?? []
        let end = address.startMinute + durationMinutes
        return entries.contains {
            TimeSlotMath.overlapMinutes(entryStart: $0.startMinute, entryDuration: $0.durationMinutes, rangeStart: address.startMinute, rangeEnd: end) > 0
        }
    }

    func fetchEntries(forDayKeys dayKeys: Set<String>) -> [SlotAddress: TimeEntry] {
        var byAddress: [SlotAddress: TimeEntry] = [:]
        for dk in dayKeys {
            guard let parsed = DayKey(rawValue: dk) else { continue }
            let entries = (try? modelContext.fetch(FetchDescriptor<TimeEntry>(predicate: #Predicate { $0.dayKey == dk }))) ?? []
            for entry in entries {
                byAddress[SlotAddress(dayKey: parsed, startMinute: entry.startMinute)] = entry
            }
        }
        return byAddress
    }

    func upsertSlots(
        _ addresses: [SlotAddress],
        category: SliceCategory?,
        note: String?,
        updateCategory: Bool,
        updateNote: Bool,
        durationMinutes: Int,
        onlyAssignCategoryIfMissing: Bool = false,
        actionName: String = "Edit Slots"
    ) {
        guard !addresses.isEmpty else { return }
        var allChanges: [SlotChange] = []
        for (dayKey, dayAddresses) in Dictionary(grouping: Set(addresses), by: \.dayKey) {
            let before = fetchEntries(forDayKeys: [dayKey.rawValue]).values.map(\.intervalRecord)
            let after = dayAddresses.sorted().reduce(before) { recs, addr in
                IntervalReconciler.reconcileUpsert(
                    existing: recs, targetStart: addr.startMinute, targetDuration: durationMinutes,
                    categoryID: category?.id, note: note, updateCategory: updateCategory,
                    updateNote: updateNote, onlyAssignCategoryIfMissing: onlyAssignCategoryIfMissing
                )
            }
            allChanges.append(contentsOf: IntervalReconciler.diffChanges(dayKey: dayKey, before: before, after: after))
        }
        commitChanges(allChanges, actionName: actionName)
    }

    func applyNote(
        to addresses: [SlotAddress],
        text: String,
        suggestedCategoryID: UUID?,
        categories: [SliceCategory],
        durationMinutes: Int
    ) {
        let matchedCat = suggestedCategoryID.flatMap { id in categories.first { $0.id == id } }
        upsertSlots(
            addresses, category: matchedCat, note: text,
            updateCategory: matchedCat != nil, updateNote: true,
            durationMinutes: durationMinutes, onlyAssignCategoryIfMissing: matchedCat != nil,
            actionName: "Edit Note"
        )
    }

    func fillDown(slots: Set<SlotAddress>, durationMinutes: Int) {
        guard !slots.isEmpty else { return }
        var allChanges: [SlotChange] = []
        for (dayKey, dayAddresses) in Dictionary(grouping: slots, by: \.dayKey) {
            let before = fetchEntries(forDayKeys: [dayKey.rawValue]).values.map(\.intervalRecord)
            let after = IntervalReconciler.reconcileFillDown(
                existing: before,
                selectedStarts: dayAddresses.map(\.startMinute),
                durationMinutes: durationMinutes
            )
            allChanges.append(contentsOf: IntervalReconciler.diffChanges(dayKey: dayKey, before: before, after: after))
        }
        commitChanges(allChanges, actionName: "Fill Down")
    }

    func repeatFill(sourceSlots: Set<SlotAddress>, targetSlots: Set<SlotAddress>, durationMinutes: Int) {
        guard !sourceSlots.isEmpty, !targetSlots.isEmpty else { return }
        let sourcesByDay = Dictionary(grouping: sourceSlots, by: \.dayKey)
        let targetsByDay = Dictionary(grouping: targetSlots, by: \.dayKey)
        var allChanges: [SlotChange] = []
        for (dayKey, dayTargets) in targetsByDay {
            guard let daySources = sourcesByDay[dayKey], !daySources.isEmpty else { continue }
            let before = fetchEntries(forDayKeys: [dayKey.rawValue]).values.map(\.intervalRecord)
            let after = IntervalReconciler.reconcileRepeatFill(
                existing: before,
                sourceStarts: daySources.map(\.startMinute),
                targetStarts: dayTargets.map(\.startMinute),
                durationMinutes: durationMinutes
            )
            allChanges.append(contentsOf: IntervalReconciler.diffChanges(dayKey: dayKey, before: before, after: after))
        }
        commitChanges(allChanges, actionName: "Fill Down")
    }

    func clearSlots(_ addresses: [SlotAddress], durationMinutes: Int? = nil, actionName: String = "Clear Slots") {
        guard !addresses.isEmpty else { return }
        var allChanges: [SlotChange] = []
        for (dayKey, dayAddresses) in Dictionary(grouping: Set(addresses), by: \.dayKey) {
            let existing = fetchEntries(forDayKeys: [dayKey.rawValue])
            if let durationMinutes {
                let before = existing.values.map(\.intervalRecord)
                let after = dayAddresses.sorted().reduce(before) { recs, addr in
                    IntervalReconciler.reconcileClear(existing: recs, targetStart: addr.startMinute, targetDuration: durationMinutes)
                }
                allChanges.append(contentsOf: IntervalReconciler.diffChanges(dayKey: dayKey, before: before, after: after))
            } else {
                for addr in dayAddresses {
                    if let entry = existing[addr] {
                        allChanges.append(SlotChange(address: addr, before: entry.slotState, after: nil))
                    }
                }
            }
        }
        commitChanges(allChanges, actionName: actionName)
    }

    func updateEntry(_ entry: TimeEntry, category: SliceCategory?, note: String, actionName: String = "Edit Entry") {
        let before = entry.slotState
        entry.category = category
        entry.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.updatedAt = Date()
        if let dk = entry.parsedDayKey, before != entry.slotState {
            undoStack.record(SlotEditCommand(
                actionName: actionName,
                changes: [SlotChange(address: SlotAddress(dayKey: dk, startMinute: entry.startMinute), before: before, after: entry.slotState)]
            ))
        }
        save()
    }

    func undo() {
        guard let cmd = undoStack.popUndo() else { return }
        applySlotStates(cmd.changes.map { ($0.address, $0.before) })
    }

    func redo() {
        guard let cmd = undoStack.popRedo() else { return }
        applySlotStates(cmd.changes.map { ($0.address, $0.after) })
    }

    private func commitChanges(_ changes: [SlotChange], actionName: String) {
        guard !changes.isEmpty else { return }
        applySlotStates(changes.map { ($0.address, $0.after) }, shouldSave: false)
        undoStack.record(SlotEditCommand(actionName: actionName, changes: changes))
        save()
    }

    private func applySlotStates(_ updates: [(address: SlotAddress, state: SlotState?)], shouldSave: Bool = true) {
        let allCats = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
        let catByID = Dictionary(uniqueKeysWithValues: allCats.map { ($0.id, $0) })
        var byAddress = fetchEntries(forDayKeys: Set(updates.map(\.address.dayKey.rawValue)))

        for (address, state) in updates {
            if let state {
                let category = state.categoryID.flatMap { catByID[$0] }
                if let existing = byAddress[address] {
                    existing.durationMinutes = state.durationMinutes
                    existing.category = category
                    existing.note = state.note
                    existing.updatedAt = Date()
                } else {
                    let entry = TimeEntry(
                        dayKey: address.dayKey.rawValue, startMinute: address.startMinute,
                        durationMinutes: state.durationMinutes, note: state.note, category: category
                    )
                    modelContext.insert(entry)
                    byAddress[address] = entry
                }
            } else if let existing = byAddress[address] {
                modelContext.delete(existing)
                byAddress.removeValue(forKey: address)
            }
        }
        if shouldSave { save() }
    }

    // MARK: - Category CRUD

    func addCategory(name: String, colorHex: String, shortcutKey: String?, examples: String = "") -> SliceCategory {
        let all = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
        let nextOrder = (all.map(\.sortOrder).max() ?? -1) + 1
        let normalizedKey = sanitizeShortcut(shortcutKey)
        if let key = normalizedKey {
            for item in all where item.shortcutKey == key { item.shortcutKey = nil }
        }
        let category = SliceCategory(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines), colorHex: colorHex,
            sortOrder: nextOrder, shortcutKey: normalizedKey, examples: examples.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        modelContext.insert(category)
        save()
        return category
    }

    func updateCategory(_ category: SliceCategory, name: String, colorHex: String, shortcutKey: String?, examples: String = "") {
        let all = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
        let normalizedKey = sanitizeShortcut(shortcutKey)
        if let key = normalizedKey {
            for other in all where other.id != category.id && other.shortcutKey == key { other.shortcutKey = nil }
        }
        category.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        category.colorHex = colorHex
        category.shortcutKey = normalizedKey
        category.examples = examples.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    func moveCategory(_ category: SliceCategory, direction: Int, allSorted: [SliceCategory]) {
        guard let idx = allSorted.firstIndex(where: { $0.id == category.id }),
              allSorted.indices.contains(idx + direction) else { return }
        var list = allSorted
        list.swapAt(idx, idx + direction)
        for (i, item) in list.enumerated() { item.sortOrder = i }
        save()
    }

    func toggleArchive(_ category: SliceCategory) {
        category.isArchived.toggle()
        if category.isArchived { category.shortcutKey = nil }
        save()
    }

    func deleteCategory(_ category: SliceCategory) {
        modelContext.delete(category)
        save()
    }

    // MARK: - Saved Filters

    func saveFilter(name: String, filter: AnalyticsFilter, preset: DateRangePreset) {
        let all = (try? modelContext.fetch(FetchDescriptor<SavedFilter>())) ?? []
        modelContext.insert(SavedFilter(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            datePresetRaw: preset.rawValue,
            customStartDayKey: filter.startDay.rawValue,
            customEndDayKey: filter.endDay.rawValue,
            timeStartMinute: filter.timeStartMinute,
            timeEndMinute: filter.timeEndMinute,
            weekdaysMask: AnalyticsFilter.encodeWeekdaysMask(filter.allowedWeekdays),
            sortOrder: (all.map(\.sortOrder).max() ?? -1) + 1
        ))
        save()
    }

    func deleteSavedFilter(_ filter: SavedFilter) {
        modelContext.delete(filter)
        save()
    }

    // MARK: - Import

    @discardableResult
    func importBackup(_ payload: BackupPayload, replaceExisting: Bool) -> (categories: Int, entries: Int) {
        if replaceExisting {
            for e in (try? modelContext.fetch(FetchDescriptor<TimeEntry>())) ?? [] { modelContext.delete(e) }
            for c in (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? [] { modelContext.delete(c) }
            undoStack.clear()
            save()
        }

        let currentCats = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
        var catByID = Dictionary(uniqueKeysWithValues: currentCats.map { ($0.id, $0) })
        var catByName = Dictionary(uniqueKeysWithValues: currentCats.map { ($0.name.lowercased(), $0) })
        var importedCats = 0

        for snap in payload.categories {
            if let existing = catByID[snap.id] {
                existing.name = snap.name; existing.colorHex = snap.colorHex; existing.sortOrder = snap.sortOrder
                existing.shortcutKey = snap.shortcutKey; existing.examples = snap.examples; existing.isArchived = snap.isArchived
            } else if let existingByName = catByName[snap.name.lowercased()] {
                catByID[snap.id] = existingByName
            } else {
                let model = SliceCategory(
                    id: snap.id, name: snap.name, colorHex: snap.colorHex, sortOrder: snap.sortOrder,
                    shortcutKey: snap.shortcutKey, examples: snap.examples, isArchived: snap.isArchived
                )
                modelContext.insert(model)
                catByID[snap.id] = model; catByName[snap.name.lowercased()] = model
                importedCats += 1
            }
        }

        var entryByAddress = allEntriesByAddress()
        for snap in payload.entries {
            upsertImportedEntry(
                id: snap.id, address: snap.address, durationMinutes: snap.durationMinutes,
                note: snap.note, category: snap.categoryID.flatMap { catByID[$0] },
                updatedAt: snap.updatedAt, into: &entryByAddress
            )
        }
        save()
        return (importedCats, payload.entries.count)
    }

    @discardableResult
    func importRows(_ rows: [ImportedEntryRow]) -> (createdCategories: Int, importedEntries: Int) {
        let currentCats = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
        var catByName = Dictionary(uniqueKeysWithValues: currentCats.map { ($0.name.lowercased(), $0) })
        var nextSortOrder = (currentCats.map(\.sortOrder).max() ?? -1) + 1
        var createdCats = 0

        func resolveCategory(named raw: String) -> SliceCategory? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let key = trimmed.lowercased()
            if let existing = catByName[key] { return existing }
            let cat = SliceCategory(
                name: trimmed, colorHex: RGBAColor.pastelPresets[nextSortOrder % RGBAColor.pastelPresets.count],
                sortOrder: nextSortOrder, shortcutKey: nextSortOrder < 9 ? String(nextSortOrder + 1) : nil
            )
            nextSortOrder += 1; createdCats += 1
            modelContext.insert(cat)
            catByName[key] = cat
            return cat
        }

        var entryByAddress = allEntriesByAddress()
        for row in rows {
            upsertImportedEntry(
                id: UUID(), address: SlotAddress(dayKey: row.dayKey, startMinute: row.startMinute),
                durationMinutes: row.durationMinutes, note: row.note,
                category: resolveCategory(named: row.categoryName), updatedAt: Date(), into: &entryByAddress
            )
        }
        save()
        return (createdCats, rows.count)
    }

    // MARK: - Helpers

    private func allEntriesByAddress() -> [SlotAddress: TimeEntry] {
        var map: [SlotAddress: TimeEntry] = [:]
        for e in (try? modelContext.fetch(FetchDescriptor<TimeEntry>())) ?? [] {
            if let dk = e.parsedDayKey { map[SlotAddress(dayKey: dk, startMinute: e.startMinute)] = e }
        }
        return map
    }

    private func upsertImportedEntry(
        id: UUID, address: SlotAddress, durationMinutes: Int, note: String,
        category: SliceCategory?, updatedAt: Date, into map: inout [SlotAddress: TimeEntry]
    ) {
        if let existing = map[address] {
            existing.durationMinutes = durationMinutes; existing.category = category
            existing.note = note; existing.updatedAt = updatedAt
        } else {
            let model = TimeEntry(
                id: id, dayKey: address.dayKey.rawValue, startMinute: address.startMinute,
                durationMinutes: durationMinutes, note: note, category: category, updatedAt: updatedAt
            )
            modelContext.insert(model)
            map[address] = model
        }
    }

    private func sanitizeShortcut(_ raw: String?) -> String? {
        guard let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              t.count == 1, let ch = t.first, ("1"..."9").contains(ch) else { return nil }
        return String(ch)
    }
}
