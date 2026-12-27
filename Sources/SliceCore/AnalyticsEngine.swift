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
}

public struct AnalyticsReport: Sendable, Equatable {
    public let totalMinutes: Int
    public let activeDaysCount: Int
    public let coveragePercent: Double
    public let categoryTotals: [CategoryTotal]
    public let topNotes: [NoteTotal]

    public static let empty = AnalyticsReport(
        totalMinutes: 0,
        activeDaysCount: 0,
        coveragePercent: 0,
        categoryTotals: [],
        topNotes: []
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

        var weighted: [(entry: EntrySnapshot, overlap: Int)] = []
        weighted.reserveCapacity(entries.count)

        for entry in entries where filter.matchesDay(entry.dayKey) {
            let overlap = TimeSlotMath.overlapMinutes(
                entryStart: entry.startMinute,
                entryDuration: entry.durationMinutes,
                rangeStart: filter.timeStartMinute,
                rangeEnd: filter.timeEndMinute
            )
            if overlap > 0 {
                weighted.append((entry, overlap))
            }
        }

        let matchingDaysCount = DayKey.enumerate(from: filter.startDay, to: filter.endDay)
            .filter { filter.allowedWeekdays.contains($0.weekday) }.count
        let totalPossibleMinutes = matchingDaysCount * max(0, filter.timeEndMinute - filter.timeStartMinute)
        let totalMinutes = weighted.reduce(0) { $0 + $1.overlap }
        let activeDaysCount = Set(weighted.map(\.entry.dayKey)).count
        let coverage = totalPossibleMinutes > 0 ? min(1.0, Double(totalMinutes) / Double(totalPossibleMinutes)) : 0

        func meta(for categoryID: UUID?) -> (name: String, hex: String, sortIndex: Int) {
            if let cid = categoryID, let cat = categoryByID[cid] {
                return (cat.name, cat.colorHex, orderedCategoryIDs.firstIndex(of: cid) ?? Int.max - 1)
            }
            return (uncategorizedName, uncategorizedHex, Int.max)
        }

        var catMinutes: [UUID?: Int] = [:]
        var catSlots: [UUID?: Int] = [:]
        for item in weighted {
            catMinutes[item.entry.categoryID, default: 0] += item.overlap
            catSlots[item.entry.categoryID, default: 0] += 1
        }
        let categoryTotals: [CategoryTotal] = catMinutes
            .compactMap { cid, mins in
                guard mins > 0 else { return nil }
                let m = meta(for: cid)
                return CategoryTotal(
                    categoryID: cid,
                    name: m.name,
                    colorHex: m.hex,
                    minutes: mins,
                    slotCount: catSlots[cid] ?? 0,
                    percentage: totalMinutes > 0 ? Double(mins) / Double(totalMinutes) : 0
                )
            }
            .sorted { a, b in
                a.minutes != b.minutes ? a.minutes > b.minutes : meta(for: a.categoryID).sortIndex < meta(for: b.categoryID).sortIndex
            }

        var noteAcc: [String: (minutes: Int, count: Int, casings: [String: Int], cats: [UUID?: Int])] = [:]
        for item in weighted {
            let trimmed = item.entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            var acc = noteAcc[key] ?? (0, 0, [:], [:])
            acc.minutes += item.overlap
            acc.count += 1
            acc.casings[trimmed, default: 0] += item.overlap
            acc.cats[item.entry.categoryID, default: 0] += item.overlap
            noteAcc[key] = acc
        }
        let topNotes: [NoteTotal] = noteAcc
            .map { key, acc in
                let display = acc.casings.max(by: { $0.value < $1.value })?.key ?? key
                let domCatID = acc.cats.max(by: { $0.value < $1.value })?.key ?? nil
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
            .sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }

        return AnalyticsReport(
            totalMinutes: totalMinutes,
            activeDaysCount: activeDaysCount,
            coveragePercent: coverage,
            categoryTotals: categoryTotals,
            topNotes: topNotes
        )
    }
}
