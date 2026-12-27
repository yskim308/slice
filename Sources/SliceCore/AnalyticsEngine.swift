import Foundation

public struct CategoryTotal: Sendable, Identifiable, Equatable {
    public let categoryID: UUID?
    public let name: String
    public let colorHex: String
    public let minutes: Int
    public let slotCount: Int
    public let percentage: Double

    public var id: String { categoryID?.uuidString ?? "uncategorized" }
    public var hours: Double { Double(minutes) / 60.0 }

    public var formattedSummary: String {
        let pct = Int((percentage * 100.0).rounded())
        return "\(name) — \(minutes) min (\(pct)%)"
    }
}

public struct TrendPoint: Sendable, Identifiable, Equatable {
    public let bucketKey: String
    public let label: String
    public let startDay: DayKey
    public let categoryID: UUID?
    public let categoryName: String
    public let colorHex: String
    public let minutes: Int

    public var id: String { "\(bucketKey)|\(categoryID?.uuidString ?? "none")" }
    public var hours: Double { Double(minutes) / 60.0 }
}

public struct HourlyPoint: Sendable, Identifiable, Equatable {
    /// Hour offset from 00:00 of the logical day (e.g., 8 = 08:00, 24 = 00:00 +1, 25 = 01:00 +1).
    public let logicalHour: Int
    public let label: String
    public let categoryID: UUID?
    public let categoryName: String
    public let colorHex: String
    public let minutes: Int
    public let averageMinutesPerActiveDay: Double

    public var id: String { "\(logicalHour)|\(categoryID?.uuidString ?? "none")" }
}

public struct WeekdayPoint: Sendable, Identifiable, Equatable {
    /// 1 = Sunday ... 7 = Saturday
    public let weekday: Int
    public let label: String
    public let categoryID: UUID?
    public let categoryName: String
    public let colorHex: String
    public let totalMinutes: Int
    public let averageHours: Double

    public var id: String { "\(weekday)|\(categoryID?.uuidString ?? "none")" }
}

public struct NoteTotal: Sendable, Identifiable, Equatable {
    public let normalizedKey: String
    public let displayName: String
    public let minutes: Int
    public let count: Int
    public let primaryCategoryID: UUID?
    public let primaryCategoryName: String
    public let primaryColorHex: String

    public var id: String { normalizedKey }
    public var hours: Double { Double(minutes) / 60.0 }
}

public struct HeatmapCell: Sendable, Identifiable, Equatable {
    public let dayKey: DayKey
    public let logicalHour: Int
    public let totalMinutes: Int
    public let dominantCategoryID: UUID?
    public let dominantCategoryName: String
    public let dominantColorHex: String

    public var id: String { "\(dayKey.rawValue)|\(logicalHour)" }
}

public struct AnalyticsReport: Sendable, Equatable {
    public let totalMinutes: Int
    public let activeDaysCount: Int
    public let matchingDaysCount: Int
    public let averageMinutesPerActiveDay: Double
    public let coveragePercent: Double
    public let longestStreakMinutes: Int
    public let longestStreakCategoryName: String?
    public let categoryTotals: [CategoryTotal]
    public let dailyTrends: [TrendPoint]
    public let weeklyTrends: [TrendPoint]
    public let hourlyProfile: [HourlyPoint]
    public let weekdayProfile: [WeekdayPoint]
    public let topNotes: [NoteTotal]
    public let heatmapCells: [HeatmapCell]

    public static let empty = AnalyticsReport(
        totalMinutes: 0,
        activeDaysCount: 0,
        matchingDaysCount: 0,
        averageMinutesPerActiveDay: 0,
        coveragePercent: 0,
        longestStreakMinutes: 0,
        longestStreakCategoryName: nil,
        categoryTotals: [],
        dailyTrends: [],
        weeklyTrends: [],
        hourlyProfile: [],
        weekdayProfile: [],
        topNotes: [],
        heatmapCells: []
    )
}

public enum AnalyticsEngine {
    public static let uncategorizedName = "Uncategorized"
    public static let uncategorizedHex = "#CBD5E1"

    public static func compute(
        entries: [EntrySnapshot],
        categories: [CategorySnapshot],
        filter: AnalyticsFilter,
        weekStartsOnMonday: Bool = false
    ) -> AnalyticsReport {
        let categoryByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        let orderedCategoryIDs = categories.sorted(by: { $0.sortOrder < $1.sortOrder }).map(\.id)
        let queryLower = filter.noteQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Filter matching entries and calculate exact overlap minutes inside [timeStart, timeEnd).
        struct WeightedEntry {
            let entry: EntrySnapshot
            let overlap: Int
        }

        var weighted: [WeightedEntry] = []
        weighted.reserveCapacity(entries.count)

        for entry in entries {
            guard filter.matchesDay(entry.dayKey) else { continue }
            if !filter.selectedCategoryIDs.isEmpty {
                guard let cid = entry.categoryID, filter.selectedCategoryIDs.contains(cid) else {
                    continue
                }
            }
            if !queryLower.isEmpty {
                let noteMatch = entry.note.lowercased().contains(queryLower)
                let catNameMatch = entry.categoryID.flatMap { categoryByID[$0]?.name.lowercased().contains(queryLower) } ?? false
                guard noteMatch || catNameMatch else { continue }
            }
            let overlap = TimeSlotMath.overlapMinutes(
                entryStart: entry.startMinute,
                entryDuration: entry.durationMinutes,
                rangeStart: filter.timeStartMinute,
                rangeEnd: filter.timeEndMinute
            )
            guard overlap > 0 else { continue }
            weighted.append(WeightedEntry(entry: entry, overlap: overlap))
        }

        let matchingDays = DayKey.enumerate(from: filter.startDay, to: filter.endDay)
            .filter { filter.allowedWeekdays.contains($0.weekday) }
        let matchingDaysCount = matchingDays.count
        let windowMinutesPerDay = max(0, filter.timeEndMinute - filter.timeStartMinute)
        let totalPossibleMinutes = matchingDaysCount * windowMinutesPerDay

        let totalMinutes = weighted.reduce(0) { $0 + $1.overlap }
        let activeDays = Set(weighted.map { $0.entry.dayKey })
        let activeDaysCount = activeDays.count
        let avgPerActiveDay = activeDaysCount > 0 ? Double(totalMinutes) / Double(activeDaysCount) : 0
        let coverage = totalPossibleMinutes > 0 ? min(1.0, Double(totalMinutes) / Double(totalPossibleMinutes)) : 0

        // Helper to resolve category metadata.
        func meta(for categoryID: UUID?) -> (name: String, hex: String, sortIndex: Int) {
            if let cid = categoryID, let cat = categoryByID[cid] {
                let idx = orderedCategoryIDs.firstIndex(of: cid) ?? Int.max - 1
                return (cat.name, cat.colorHex, idx)
            }
            return (uncategorizedName, uncategorizedHex, Int.max)
        }

        // Category totals.
        var catMinutes: [UUID?: Int] = [:]
        var catSlots: [UUID?: Int] = [:]
        for item in weighted {
            catMinutes[item.entry.categoryID, default: 0] += item.overlap
            catSlots[item.entry.categoryID, default: 0] += 1
        }
        let categoryTotals: [CategoryTotal] = catMinutes.keys
            .compactMap { cid -> CategoryTotal? in
                let mins = catMinutes[cid] ?? 0
                guard mins > 0 else { return nil }
                let m = meta(for: cid)
                let pct = totalMinutes > 0 ? Double(mins) / Double(totalMinutes) : 0
                return CategoryTotal(
                    categoryID: cid,
                    name: m.name,
                    colorHex: m.hex,
                    minutes: mins,
                    slotCount: catSlots[cid] ?? 0,
                    percentage: pct
                )
            }
            .sorted { a, b in
                if a.minutes != b.minutes { return a.minutes > b.minutes }
                return meta(for: a.categoryID).sortIndex < meta(for: b.categoryID).sortIndex
            }

        let presentCategoryIDs: [UUID?] = categoryTotals.map(\.categoryID)

        // Longest consecutive streak within the same category inside a day.
        var streakTargetID: UUID? = categoryTotals.first?.categoryID
        if let goodCat = categories.first(where: { $0.name.lowercased() == "good" }),
           (catMinutes[goodCat.id] ?? 0) > 0 {
            streakTargetID = goodCat.id
        }
        var longestStreak = 0
        if let targetID = streakTargetID {
            let targetByDay = Dictionary(grouping: weighted.filter { $0.entry.categoryID == targetID }, by: { $0.entry.dayKey })
            for (_, items) in targetByDay {
                let sorted = items.sorted { $0.entry.startMinute < $1.entry.startMinute }
                var currentRun = 0
                var previousEnd: Int? = nil
                for item in sorted {
                    let s = max(item.entry.startMinute, filter.timeStartMinute)
                    let e = min(item.entry.endMinute, filter.timeEndMinute)
                    if let prev = previousEnd, s == prev {
                        currentRun += (e - s)
                    } else {
                        currentRun = (e - s)
                    }
                    longestStreak = max(longestStreak, currentRun)
                    previousEnd = e
                }
            }
        }
        let longestStreakCatName = streakTargetID.flatMap { categoryByID[$0]?.name }

        // Daily trends.
        var dailyBuckets: [DayKey: [UUID?: Int]] = [:]
        for item in weighted {
            dailyBuckets[item.entry.dayKey, default: [:]][item.entry.categoryID, default: 0] += item.overlap
        }
        var dailyTrends: [TrendPoint] = []
        let sortedTrendDays = dailyBuckets.keys.sorted()
        for day in sortedTrendDays {
            guard let map = dailyBuckets[day] else { continue }
            for cid in presentCategoryIDs {
                let mins = map[cid] ?? 0
                guard mins > 0 else { continue }
                let m = meta(for: cid)
                dailyTrends.append(TrendPoint(
                    bucketKey: day.rawValue,
                    label: day.formattedMonthDay,
                    startDay: day,
                    categoryID: cid,
                    categoryName: m.name,
                    colorHex: m.hex,
                    minutes: mins
                ))
            }
        }

        // Weekly trends.
        var weeklyBuckets: [DayKey: [UUID?: Int]] = [:]
        for item in weighted {
            let ws = item.entry.dayKey.weekStart(weekStartsOnMonday: weekStartsOnMonday)
            weeklyBuckets[ws, default: [:]][item.entry.categoryID, default: 0] += item.overlap
        }
        var weeklyTrends: [TrendPoint] = []
        for ws in weeklyBuckets.keys.sorted() {
            guard let map = weeklyBuckets[ws] else { continue }
            for cid in presentCategoryIDs {
                let mins = map[cid] ?? 0
                guard mins > 0 else { continue }
                let m = meta(for: cid)
                weeklyTrends.append(TrendPoint(
                    bucketKey: ws.rawValue,
                    label: ws.formattedMonthDay,
                    startDay: ws,
                    categoryID: cid,
                    categoryName: m.name,
                    colorHex: m.hex,
                    minutes: mins
                ))
            }
        }

        // Hourly profile (split entries across logical hour boundaries).
        let startHour = filter.timeStartMinute / 60
        let endHour = Int(ceil(Double(filter.timeEndMinute) / 60.0))
        var hourlyBuckets: [Int: [UUID?: Int]] = [:]
        var heatmapBuckets: [DayKey: [Int: [UUID?: Int]]] = [:]

        for item in weighted {
            let clampedStart = max(item.entry.startMinute, filter.timeStartMinute)
            let clampedEnd = min(item.entry.endMinute, filter.timeEndMinute)
            let hStart = clampedStart / 60
            let hEnd = Int(ceil(Double(clampedEnd) / 60.0))
            for hour in hStart..<max(hStart + 1, hEnd) {
                let overlap = TimeSlotMath.overlapMinutes(
                    entryStart: clampedStart,
                    entryDuration: clampedEnd - clampedStart,
                    rangeStart: hour * 60,
                    rangeEnd: (hour + 1) * 60
                )
                guard overlap > 0 else { continue }
                hourlyBuckets[hour, default: [:]][item.entry.categoryID, default: 0] += overlap
                heatmapBuckets[item.entry.dayKey, default: [:]][hour, default: [:]][item.entry.categoryID, default: 0] += overlap
            }
        }

        var hourlyProfile: [HourlyPoint] = []
        let activeDivisor = max(1, activeDaysCount)
        if endHour > startHour {
            for hour in startHour..<endHour {
                let formatted = TimeSlotMath.formatMinute(hour * 60)
                let label = formatted.isNextDay ? "\(String(format: "%02d", hour % 24))+" : String(format: "%02d", hour % 24)
                let map = hourlyBuckets[hour] ?? [:]
                for cid in presentCategoryIDs {
                    let mins = map[cid] ?? 0
                    guard mins > 0 else { continue }
                    let m = meta(for: cid)
                    hourlyProfile.append(HourlyPoint(
                        logicalHour: hour,
                        label: label,
                        categoryID: cid,
                        categoryName: m.name,
                        colorHex: m.hex,
                        minutes: mins,
                        averageMinutesPerActiveDay: Double(mins) / Double(activeDivisor)
                    ))
                }
            }
        }

        // Weekday profile (average hours across active occurrences of each weekday).
        var weekdayTotals: [Int: [UUID?: Int]] = [:]
        var weekdayOccurrences: [Int: Set<DayKey>] = [:]
        for item in weighted {
            let wd = item.entry.dayKey.weekday
            weekdayTotals[wd, default: [:]][item.entry.categoryID, default: 0] += item.overlap
            weekdayOccurrences[wd, default: []].insert(item.entry.dayKey)
        }
        let weekdayOrder = weekStartsOnMonday ? [2, 3, 4, 5, 6, 7, 1] : [1, 2, 3, 4, 5, 6, 7]
        let weekdayLabels = [1: "Sun", 2: "Mon", 3: "Tue", 4: "Wed", 5: "Thu", 6: "Fri", 7: "Sat"]
        var weekdayProfile: [WeekdayPoint] = []
        for wd in weekdayOrder {
            guard let map = weekdayTotals[wd] else { continue }
            let dayCount = max(1, weekdayOccurrences[wd]?.count ?? 1)
            for cid in presentCategoryIDs {
                let mins = map[cid] ?? 0
                guard mins > 0 else { continue }
                let m = meta(for: cid)
                weekdayProfile.append(WeekdayPoint(
                    weekday: wd,
                    label: weekdayLabels[wd] ?? "?",
                    categoryID: cid,
                    categoryName: m.name,
                    colorHex: m.hex,
                    totalMinutes: mins,
                    averageHours: (Double(mins) / 60.0) / Double(dayCount)
                ))
            }
        }

        // Top notes grouped case-insensitively with canonical casing.
        struct NoteAccumulator {
            var minutes: Int = 0
            var count: Int = 0
            var casingCounts: [String: Int] = [:]
            var categoryMinutes: [UUID?: Int] = [:]
        }
        var noteAcc: [String: NoteAccumulator] = [:]
        for item in weighted {
            let trimmed = item.entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            var acc = noteAcc[key, default: NoteAccumulator()]
            acc.minutes += item.overlap
            acc.count += 1
            acc.casingCounts[trimmed, default: 0] += item.overlap
            acc.categoryMinutes[item.entry.categoryID, default: 0] += item.overlap
            noteAcc[key] = acc
        }
        let topNotes: [NoteTotal] = noteAcc.map { (key, acc) in
            let display = acc.casingCounts.max(by: { $0.value < $1.value })?.key ?? key
            let domCatID = acc.categoryMinutes.max(by: { $0.value < $1.value })?.key ?? nil
            let m = meta(for: domCatID)
            return NoteTotal(
                normalizedKey: key,
                displayName: display,
                minutes: acc.minutes,
                count: acc.count,
                primaryCategoryID: domCatID,
                primaryCategoryName: m.name,
                primaryColorHex: m.hex
            )
        }
        .sorted {
            if $0.minutes != $1.minutes { return $0.minutes > $1.minutes }
            return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }

        // Heatmap cells (day × hour).
        var heatmapCells: [HeatmapCell] = []
        for day in heatmapBuckets.keys.sorted() {
            guard let hoursMap = heatmapBuckets[day] else { continue }
            for hour in hoursMap.keys.sorted() {
                guard let catMap = hoursMap[hour] else { continue }
                let total = catMap.values.reduce(0, +)
                guard total > 0 else { continue }
                let domCatID = catMap.max(by: { $0.value < $1.value })?.key ?? nil
                let m = meta(for: domCatID)
                heatmapCells.append(HeatmapCell(
                    dayKey: day,
                    logicalHour: hour,
                    totalMinutes: total,
                    dominantCategoryID: domCatID,
                    dominantCategoryName: m.name,
                    dominantColorHex: m.hex
                ))
            }
        }

        return AnalyticsReport(
            totalMinutes: totalMinutes,
            activeDaysCount: activeDaysCount,
            matchingDaysCount: matchingDaysCount,
            averageMinutesPerActiveDay: avgPerActiveDay,
            coveragePercent: coverage,
            longestStreakMinutes: longestStreak,
            longestStreakCategoryName: longestStreakCatName,
            categoryTotals: categoryTotals,
            dailyTrends: dailyTrends,
            weeklyTrends: weeklyTrends,
            hourlyProfile: hourlyProfile,
            weekdayProfile: weekdayProfile,
            topNotes: topNotes,
            heatmapCells: heatmapCells
        )
    }
}
