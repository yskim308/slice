import Foundation

public enum DateRangePreset: String, CaseIterable, Sendable, Identifiable, Codable {
    case today = "Today"
    case thisWeek = "This Week"
    case last7Days = "7D"
    case last14Days = "14D"
    case last30Days = "30D"
    case thisMonth = "Month"
    case thisQuarter = "Quarter"
    case allTime = "All"
    case custom = "Custom"

    public var id: String { rawValue }

    public func resolve(
        today: DayKey,
        weekStartsOnMonday: Bool,
        allEntries: [EntrySnapshot]
    ) -> (start: DayKey, end: DayKey) {
        switch self {
        case .today:
            return (today, today)
        case .thisWeek:
            let start = today.weekStart(weekStartsOnMonday: weekStartsOnMonday)
            return (start, start.addingDays(6))
        case .last7Days:
            return (today.addingDays(-6), today)
        case .last14Days:
            return (today.addingDays(-13), today)
        case .last30Days:
            return (today.addingDays(-29), today)
        case .thisMonth:
            return (today.monthStart(), today.monthEnd())
        case .thisQuarter:
            return (today.quarterStart(), today.quarterEnd())
        case .allTime:
            if let minDay = allEntries.map(\.dayKey).min(),
               let maxDay = allEntries.map(\.dayKey).max() {
                return (minDay, maxDay)
            }
            return (today.addingDays(-6), today)
        case .custom:
            return (today.addingDays(-6), today)
        }
    }
}

public struct AnalyticsFilter: Sendable, Equatable {
    public var startDay: DayKey
    public var endDay: DayKey
    public var timeStartMinute: Int
    public var timeEndMinute: Int
    /// 1 = Sunday ... 7 = Saturday
    public var allowedWeekdays: Set<Int>
    /// Empty means include all categories (and uncategorized).
    public var selectedCategoryIDs: Set<UUID>
    public var noteQuery: String

    public static let allWeekdays: Set<Int> = [1, 2, 3, 4, 5, 6, 7]
    public static let weekdaysOnly: Set<Int> = [2, 3, 4, 5, 6]
    public static let weekendsOnly: Set<Int> = [1, 7]

    public init(
        startDay: DayKey,
        endDay: DayKey,
        timeStartMinute: Int = 480,
        timeEndMinute: Int = 1560,
        allowedWeekdays: Set<Int> = AnalyticsFilter.allWeekdays,
        selectedCategoryIDs: Set<UUID> = [],
        noteQuery: String = ""
    ) {
        self.startDay = startDay
        self.endDay = endDay
        self.timeStartMinute = timeStartMinute
        self.timeEndMinute = timeEndMinute
        self.allowedWeekdays = allowedWeekdays
        self.selectedCategoryIDs = selectedCategoryIDs
        self.noteQuery = noteQuery
    }

    public func matchesDay(_ day: DayKey) -> Bool {
        guard day >= startDay && day <= endDay else { return false }
        return allowedWeekdays.contains(day.weekday)
    }

    public static func encodeWeekdaysMask(_ set: Set<Int>) -> Int {
        var mask = 0
        for wd in set where (1...7).contains(wd) {
            mask |= (1 << (wd - 1))
        }
        return mask
    }

    public static func decodeWeekdaysMask(_ mask: Int) -> Set<Int> {
        var set = Set<Int>()
        for wd in 1...7 {
            if (mask & (1 << (wd - 1))) != 0 {
                set.insert(wd)
            }
        }
        return set.isEmpty ? allWeekdays : set
    }
}
