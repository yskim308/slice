import Foundation

/// Value-type snapshot of a category safe to pass across concurrency domains and into `SliceCore`.
public struct CategorySnapshot: Sendable, Identifiable, Hashable, Codable {
    public let id: UUID
    public let name: String
    public let colorHex: String
    public let sortOrder: Int
    public let shortcutKey: String?
    public let examples: String
    public let isArchived: Bool

    public init(
        id: UUID,
        name: String,
        colorHex: String,
        sortOrder: Int,
        shortcutKey: String? = nil,
        examples: String = "",
        isArchived: Bool = false
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.shortcutKey = shortcutKey
        self.examples = examples
        self.isArchived = isArchived
    }
}

/// Value-type snapshot of a logged discrete time entry.
public struct EntrySnapshot: Sendable, Identifiable, Hashable, Codable {
    public let id: UUID
    public let dayKey: DayKey
    public let startMinute: Int
    public let durationMinutes: Int
    public let categoryID: UUID?
    public let note: String
    public let updatedAt: Date

    public init(
        id: UUID = UUID(),
        dayKey: DayKey,
        startMinute: Int,
        durationMinutes: Int,
        categoryID: UUID?,
        note: String,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.dayKey = dayKey
        self.startMinute = startMinute
        self.durationMinutes = durationMinutes
        self.categoryID = categoryID
        self.note = note
        self.updatedAt = updatedAt
    }

    public var address: SlotAddress {
        SlotAddress(dayKey: dayKey, startMinute: startMinute)
    }

    public var endMinute: Int {
        startMinute + durationMinutes
    }
}
