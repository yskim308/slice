import Foundation
import Observation
import SwiftData
import SliceCore

@MainActor
@Observable
final class SliceStore {
    let modelContext: ModelContext
    private var undoStack = SlotUndoStack()

    /// Incremented on every persisted save so lightweight observers (like the menu bar label) can refresh without holding full-table `@Query`s.
    private(set) var revision: Int = 0

    var canUndo: Bool { undoStack.canUndo }
    var canRedo: Bool { undoStack.canRedo }
    var undoActionName: String? { undoStack.undoActionName }
    var redoActionName: String? { undoStack.redoActionName }

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func seedDefaultCategoriesIfNeeded() {
        let descriptor = FetchDescriptor<SliceCategory>()
        let existingCount = (try? modelContext.fetchCount(descriptor)) ?? 0
        guard existingCount == 0 else { return }

        let defaults: [(name: String, hex: String, key: String)] = [
            ("Good", "#BBF7D0", "1"),
            ("Bad", "#FECACA", "2"),
            ("Neutral", "#BFDBFE", "3"),
            ("Social", "#FFE599", "4")
        ]

        for (idx, item) in defaults.enumerated() {
            let cat = SliceCategory(
                name: item.name,
                colorHex: item.hex,
                sortOrder: idx,
                shortcutKey: item.key,
                examples: ""
            )
            modelContext.insert(cat)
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

    // MARK: - Snapshots

    static func snapshots(
        categories: [SliceCategory],
        entries: [TimeEntry]
    ) -> (categories: [CategorySnapshot], entries: [EntrySnapshot]) {
        let catSnaps = categories.map(\.snapshot)
        let entrySnaps = entries.compactMap(\.snapshot)
        return (catSnaps, entrySnaps)
    }

    // MARK: - Entry CRUD

    func fetchEntry(at address: SlotAddress) -> TimeEntry? {
        let dk = address.dayKey.rawValue
        let sm = address.startMinute
        let descriptor = FetchDescriptor<TimeEntry>(
            predicate: #Predicate { $0.dayKey == dk && $0.startMinute == sm }
        )
        return (try? modelContext.fetch(descriptor))?.first
    }

    func hasEntry(at address: SlotAddress) -> Bool {
        let dk = address.dayKey.rawValue
        let sm = address.startMinute
        let descriptor = FetchDescriptor<TimeEntry>(
            predicate: #Predicate { $0.dayKey == dk && $0.startMinute == sm }
        )
        return ((try? modelContext.fetchCount(descriptor)) ?? 0) > 0
    }

    func hasEntry(overlapping address: SlotAddress, durationMinutes: Int) -> Bool {
        let dk = address.dayKey.rawValue
        let descriptor = FetchDescriptor<TimeEntry>(
            predicate: #Predicate { $0.dayKey == dk }
        )
        let dayEntries = (try? modelContext.fetch(descriptor)) ?? []
        let rangeEnd = address.startMinute + durationMinutes
        return dayEntries.contains {
            TimeSlotMath.overlapMinutes(
                entryStart: $0.startMinute,
                entryDuration: $0.durationMinutes,
                rangeStart: address.startMinute,
                rangeEnd: rangeEnd
            ) > 0
        }
    }

    /// Fetches only entries belonging to the specified `dayKey` strings.
    func fetchEntries(forDayKeys dayKeys: Set<String>) -> [SlotAddress: TimeEntry] {
        var byAddress: [SlotAddress: TimeEntry] = [:]
        for dk in dayKeys {
            let descriptor = FetchDescriptor<TimeEntry>(
                predicate: #Predicate { $0.dayKey == dk }
            )
            let dayEntries = (try? modelContext.fetch(descriptor)) ?? []
            if let parsed = DayKey(rawValue: dk) {
                for entry in dayEntries {
                    byAddress[SlotAddress(dayKey: parsed, startMinute: entry.startMinute)] = entry
                }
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
        let uniqueAddresses = Set(addresses)
        let byDay = Dictionary(grouping: uniqueAddresses, by: \.dayKey)
        var allChanges: [SlotChange] = []

        for (dayKey, dayAddresses) in byDay {
            let existingMap = fetchEntries(forDayKeys: [dayKey.rawValue])
            let beforeRecords: [IntervalRecord] = existingMap.values.map {
                IntervalRecord(
                    startMinute: $0.startMinute,
                    durationMinutes: $0.durationMinutes,
                    categoryID: $0.category?.id,
                    note: $0.note
                )
            }

            var currentRecords = beforeRecords
            for addr in dayAddresses.sorted() {
                currentRecords = IntervalReconciler.reconcileUpsert(
                    existing: currentRecords,
                    targetStart: addr.startMinute,
                    targetDuration: durationMinutes,
                    categoryID: category?.id,
                    note: note,
                    updateCategory: updateCategory,
                    updateNote: updateNote,
                    onlyAssignCategoryIfMissing: onlyAssignCategoryIfMissing
                )
            }

            let dayChanges = IntervalReconciler.diffChanges(
                dayKey: dayKey,
                before: beforeRecords,
                after: currentRecords
            )
            allChanges.append(contentsOf: dayChanges)
        }

        if !allChanges.isEmpty {
            applySlotStates(allChanges.map { ($0.address, $0.after) }, shouldSave: false)
            undoStack.record(SlotEditCommand(actionName: actionName, changes: allChanges))
            save()
        }
    }

    func clearSlots(
        _ addresses: [SlotAddress],
        durationMinutes: Int? = nil,
        actionName: String = "Clear Slots"
    ) {
        guard !addresses.isEmpty else { return }
        let targetSet = Set(addresses)
        let byDay = Dictionary(grouping: targetSet, by: \.dayKey)
        var allChanges: [SlotChange] = []

        for (dayKey, dayAddresses) in byDay {
            let existingMap = fetchEntries(forDayKeys: [dayKey.rawValue])
            if let durationMinutes {
                let beforeRecords: [IntervalRecord] = existingMap.values.map {
                    IntervalRecord(
                        startMinute: $0.startMinute,
                        durationMinutes: $0.durationMinutes,
                        categoryID: $0.category?.id,
                        note: $0.note
                    )
                }
                var currentRecords = beforeRecords
                for addr in dayAddresses.sorted() {
                    currentRecords = IntervalReconciler.reconcileClear(
                        existing: currentRecords,
                        targetStart: addr.startMinute,
                        targetDuration: durationMinutes
                    )
                }
                allChanges.append(contentsOf: IntervalReconciler.diffChanges(
                    dayKey: dayKey,
                    before: beforeRecords,
                    after: currentRecords
                ))
            } else {
                for addr in dayAddresses {
                    if let entry = existingMap[addr] {
                        let before = SlotState(
                            durationMinutes: entry.durationMinutes,
                            categoryID: entry.category?.id,
                            note: entry.note
                        )
                        allChanges.append(SlotChange(address: addr, before: before, after: nil))
                    }
                }
            }
        }

        if !allChanges.isEmpty {
            applySlotStates(allChanges.map { ($0.address, $0.after) }, shouldSave: false)
            undoStack.record(SlotEditCommand(actionName: actionName, changes: allChanges))
            save()
        }
    }

    func updateEntry(
        _ entry: TimeEntry,
        category: SliceCategory?,
        note: String,
        actionName: String = "Edit Entry"
    ) {
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let before = SlotState(
            durationMinutes: entry.durationMinutes,
            categoryID: entry.category?.id,
            note: entry.note
        )
        let address = entry.parsedDayKey.map { SlotAddress(dayKey: $0, startMinute: entry.startMinute) }

        entry.category = category
        entry.note = trimmedNote
        entry.updatedAt = Date()

        let after = SlotState(
            durationMinutes: entry.durationMinutes,
            categoryID: entry.category?.id,
            note: entry.note
        )
        if let address, before != after {
            undoStack.record(SlotEditCommand(
                actionName: actionName,
                changes: [SlotChange(address: address, before: before, after: after)]
            ))
        }
        save()
    }

    func deleteEntry(_ entry: TimeEntry, actionName: String = "Delete Entry") {
        if let dk = entry.parsedDayKey {
            let addr = SlotAddress(dayKey: dk, startMinute: entry.startMinute)
            let before = SlotState(
                durationMinutes: entry.durationMinutes,
                categoryID: entry.category?.id,
                note: entry.note
            )
            undoStack.record(SlotEditCommand(
                actionName: actionName,
                changes: [SlotChange(address: addr, before: before, after: nil)]
            ))
        }
        modelContext.delete(entry)
        save()
    }

    func undo() {
        guard let command = undoStack.popUndo() else { return }
        applySlotStates(command.changes.map { ($0.address, $0.before) })
    }

    func redo() {
        guard let command = undoStack.popRedo() else { return }
        applySlotStates(command.changes.map { ($0.address, $0.after) })
    }

    private func applySlotStates(
        _ updates: [(address: SlotAddress, state: SlotState?)],
        shouldSave: Bool = true
    ) {
        let allCats = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
        let catByID = Dictionary(uniqueKeysWithValues: allCats.map { ($0.id, $0) })

        let dayKeys = Set(updates.map { $0.address.dayKey.rawValue })
        var byAddress = fetchEntries(forDayKeys: dayKeys)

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
                        dayKey: address.dayKey.rawValue,
                        startMinute: address.startMinute,
                        durationMinutes: state.durationMinutes,
                        note: state.note,
                        category: category,
                        updatedAt: Date()
                    )
                    modelContext.insert(entry)
                    byAddress[address] = entry
                }
            } else if let existing = byAddress[address] {
                modelContext.delete(existing)
                byAddress.removeValue(forKey: address)
            }
        }
        if shouldSave {
            save()
        }
    }

    // MARK: - Category CRUD

    func addCategory(
        name: String,
        colorHex: String,
        shortcutKey: String?,
        examples: String = ""
    ) -> SliceCategory {
        let all = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
        let nextOrder = (all.map(\.sortOrder).max() ?? -1) + 1
        let normalizedKey = sanitizeShortcut(shortcutKey)
        if let key = normalizedKey {
            clearShortcut(key, in: all)
        }
        let category = SliceCategory(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            colorHex: colorHex,
            sortOrder: nextOrder,
            shortcutKey: normalizedKey,
            examples: examples.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        modelContext.insert(category)
        save()
        return category
    }

    func updateCategory(
        _ category: SliceCategory,
        name: String,
        colorHex: String,
        shortcutKey: String?,
        examples: String = ""
    ) {
        let all = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
        let normalizedKey = sanitizeShortcut(shortcutKey)
        if let key = normalizedKey {
            for other in all where other.id != category.id && other.shortcutKey == key {
                other.shortcutKey = nil
            }
        }
        category.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        category.colorHex = colorHex
        category.shortcutKey = normalizedKey
        category.examples = examples.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    func moveCategory(_ category: SliceCategory, direction: Int, allSorted: [SliceCategory]) {
        guard let idx = allSorted.firstIndex(where: { $0.id == category.id }) else { return }
        let target = idx + direction
        guard allSorted.indices.contains(target) else { return }
        var list = allSorted
        list.swapAt(idx, target)
        for (i, item) in list.enumerated() {
            item.sortOrder = i
        }
        save()
    }

    func toggleArchive(_ category: SliceCategory) {
        category.isArchived.toggle()
        if category.isArchived {
            category.shortcutKey = nil
        }
        save()
    }

    func deleteCategory(_ category: SliceCategory) {
        modelContext.delete(category)
        save()
    }

    // MARK: - Saved Filters

    func saveFilter(name: String, filter: AnalyticsFilter, preset: DateRangePreset) {
        let all = (try? modelContext.fetch(FetchDescriptor<SavedFilter>())) ?? []
        let nextOrder = (all.map(\.sortOrder).max() ?? -1) + 1
        let saved = SavedFilter(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            datePresetRaw: preset.rawValue,
            customStartDayKey: filter.startDay.rawValue,
            customEndDayKey: filter.endDay.rawValue,
            timeStartMinute: filter.timeStartMinute,
            timeEndMinute: filter.timeEndMinute,
            weekdaysMask: AnalyticsFilter.encodeWeekdaysMask(filter.allowedWeekdays),
            noteQuery: filter.noteQuery,
            selectedCategoryIDsCSV: filter.selectedCategoryIDs.map(\.uuidString).joined(separator: ","),
            sortOrder: nextOrder
        )
        modelContext.insert(saved)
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
            let oldEntries = (try? modelContext.fetch(FetchDescriptor<TimeEntry>())) ?? []
            let oldCats = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
            for e in oldEntries { modelContext.delete(e) }
            for c in oldCats { modelContext.delete(c) }
            undoStack.clear()
            save()
        }

        let currentCats = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
        var catByID: [UUID: SliceCategory] = Dictionary(uniqueKeysWithValues: currentCats.map { ($0.id, $0) })
        var catByName: [String: SliceCategory] = [:]
        for c in currentCats {
            catByName[c.name.lowercased()] = c
        }

        var importedCats = 0
        for snap in payload.categories {
            if let existing = catByID[snap.id] {
                existing.name = snap.name
                existing.colorHex = snap.colorHex
                existing.sortOrder = snap.sortOrder
                existing.shortcutKey = snap.shortcutKey
                existing.examples = snap.examples
                existing.isArchived = snap.isArchived
            } else if let existingByName = catByName[snap.name.lowercased()] {
                catByID[snap.id] = existingByName
            } else {
                let model = SliceCategory(
                    id: snap.id,
                    name: snap.name,
                    colorHex: snap.colorHex,
                    sortOrder: snap.sortOrder,
                    shortcutKey: snap.shortcutKey,
                    examples: snap.examples,
                    isArchived: snap.isArchived
                )
                modelContext.insert(model)
                catByID[snap.id] = model
                catByName[snap.name.lowercased()] = model
                importedCats += 1
            }
        }

        let existingEntries = (try? modelContext.fetch(FetchDescriptor<TimeEntry>())) ?? []
        var entryByAddress: [SlotAddress: TimeEntry] = [:]
        for e in existingEntries {
            if let dk = e.parsedDayKey {
                entryByAddress[SlotAddress(dayKey: dk, startMinute: e.startMinute)] = e
            }
        }

        var importedEntries = 0
        for snap in payload.entries {
            let category = snap.categoryID.flatMap { catByID[$0] }
            if let existing = entryByAddress[snap.address] {
                existing.durationMinutes = snap.durationMinutes
                existing.category = category
                existing.note = snap.note
                existing.updatedAt = snap.updatedAt
            } else {
                let model = TimeEntry(
                    id: snap.id,
                    dayKey: snap.dayKey.rawValue,
                    startMinute: snap.startMinute,
                    durationMinutes: snap.durationMinutes,
                    note: snap.note,
                    category: category,
                    updatedAt: snap.updatedAt
                )
                modelContext.insert(model)
                entryByAddress[snap.address] = model
            }
            importedEntries += 1
        }
        save()
        return (importedCats, importedEntries)
    }

    @discardableResult
    func importRows(_ rows: [ImportedEntryRow]) -> (createdCategories: Int, importedEntries: Int) {
        let currentCats = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
        var catByName: [String: SliceCategory] = [:]
        for c in currentCats {
            catByName[c.name.lowercased()] = c
        }
        var nextSortOrder = (currentCats.map(\.sortOrder).max() ?? -1) + 1
        var createdCats = 0

        func resolveCategory(named raw: String) -> SliceCategory? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let key = trimmed.lowercased()
            if let existing = catByName[key] {
                return existing
            }
            let color = RGBAColor.pastelPresets[nextSortOrder % RGBAColor.pastelPresets.count]
            let newCat = SliceCategory(
                name: trimmed,
                colorHex: color,
                sortOrder: nextSortOrder,
                shortcutKey: nextSortOrder < 9 ? String(nextSortOrder + 1) : nil
            )
            nextSortOrder += 1
            createdCats += 1
            modelContext.insert(newCat)
            catByName[key] = newCat
            return newCat
        }

        let existingEntries = (try? modelContext.fetch(FetchDescriptor<TimeEntry>())) ?? []
        var entryByAddress: [SlotAddress: TimeEntry] = [:]
        for e in existingEntries {
            if let dk = e.parsedDayKey {
                entryByAddress[SlotAddress(dayKey: dk, startMinute: e.startMinute)] = e
            }
        }

        for row in rows {
            let cat = resolveCategory(named: row.categoryName)
            let addr = SlotAddress(dayKey: row.dayKey, startMinute: row.startMinute)
            if let existing = entryByAddress[addr] {
                existing.category = cat
                existing.note = row.note
                existing.durationMinutes = row.durationMinutes
                existing.updatedAt = Date()
            } else {
                let model = TimeEntry(
                    dayKey: row.dayKey.rawValue,
                    startMinute: row.startMinute,
                    durationMinutes: row.durationMinutes,
                    note: row.note,
                    category: cat,
                    updatedAt: Date()
                )
                modelContext.insert(model)
                entryByAddress[addr] = model
            }
        }
        save()
        return (createdCats, rows.count)
    }

    // MARK: - Helpers

    private func sanitizeShortcut(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              trimmed.count == 1,
              let ch = trimmed.first,
              ("1"..."9").contains(ch) else {
            return nil
        }
        return String(ch)
    }

    private func clearShortcut(_ key: String, in list: [SliceCategory]) {
        for item in list where item.shortcutKey == key {
            item.shortcutKey = nil
        }
    }
}
