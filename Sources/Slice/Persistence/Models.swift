import Foundation
import SwiftData
import SliceCore

@Model
final class SliceCategory {
    @Attribute(.unique) var id: UUID
    var name: String
    var colorHex: String
    var sortOrder: Int
    var shortcutKey: String?
    var examples: String
    var isArchived: Bool
    var createdAt: Date

    @Relationship(deleteRule: .nullify, inverse: \TimeEntry.category)
    var entries: [TimeEntry] = []

    init(
        id: UUID = UUID(),
        name: String,
        colorHex: String,
        sortOrder: Int,
        shortcutKey: String? = nil,
        examples: String = "",
        isArchived: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.shortcutKey = shortcutKey
        self.examples = examples
        self.isArchived = isArchived
        self.createdAt = createdAt
    }

    var snapshot: CategorySnapshot {
        CategorySnapshot(
            id: id,
            name: name,
            colorHex: colorHex,
            sortOrder: sortOrder,
            shortcutKey: shortcutKey,
            examples: examples,
            isArchived: isArchived
        )
    }
}

@Model
final class TimeEntry {
    @Attribute(.unique) var id: UUID
    var dayKey: String
    var startMinute: Int
    var durationMinutes: Int
    var note: String
    var category: SliceCategory?
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        dayKey: String,
        startMinute: Int,
        durationMinutes: Int,
        note: String = "",
        category: SliceCategory? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.dayKey = dayKey
        self.startMinute = startMinute
        self.durationMinutes = durationMinutes
        self.note = note
        self.category = category
        self.updatedAt = updatedAt
    }

    var parsedDayKey: DayKey? {
        DayKey(rawValue: dayKey)
    }

    var slotState: SlotState {
        SlotState(durationMinutes: durationMinutes, categoryID: category?.id, note: note)
    }

    var intervalRecord: IntervalRecord {
        IntervalRecord(
            startMinute: startMinute,
            durationMinutes: durationMinutes,
            categoryID: category?.id,
            note: note
        )
    }

    var snapshot: EntrySnapshot? {
        guard let dk = DayKey(rawValue: dayKey) else { return nil }
        return EntrySnapshot(
            id: id,
            dayKey: dk,
            startMinute: startMinute,
            durationMinutes: durationMinutes,
            categoryID: category?.id,
            note: note,
            updatedAt: updatedAt
        )
    }
}

@Model
final class SavedFilter {
    @Attribute(.unique) var id: UUID
    var name: String
    var datePresetRaw: String
    var customStartDayKey: String
    var customEndDayKey: String
    var timeStartMinute: Int
    var timeEndMinute: Int
    var weekdaysMask: Int
    var noteQuery: String
    var selectedCategoryIDsCSV: String
    var sortOrder: Int

    init(
        id: UUID = UUID(),
        name: String,
        datePresetRaw: String,
        customStartDayKey: String,
        customEndDayKey: String,
        timeStartMinute: Int,
        timeEndMinute: Int,
        weekdaysMask: Int = 0b111_1111,
        noteQuery: String = "",
        selectedCategoryIDsCSV: String = "",
        sortOrder: Int = 0
    ) {
        self.id = id
        self.name = name
        self.datePresetRaw = datePresetRaw
        self.customStartDayKey = customStartDayKey
        self.customEndDayKey = customEndDayKey
        self.timeStartMinute = timeStartMinute
        self.timeEndMinute = timeEndMinute
        self.weekdaysMask = weekdaysMask
        self.noteQuery = noteQuery
        self.selectedCategoryIDsCSV = selectedCategoryIDsCSV
        self.sortOrder = sortOrder
    }

    var selectedCategoryIDs: Set<UUID> {
        Set(selectedCategoryIDsCSV.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }
}
