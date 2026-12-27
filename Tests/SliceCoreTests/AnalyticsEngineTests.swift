import XCTest
@testable import SliceCore

final class AnalyticsEngineTests: XCTestCase {
    private let good = CategorySnapshot(id: UUID(), name: "Good", colorHex: "#BBF7D0", sortOrder: 0, shortcutKey: "1")
    private let bad = CategorySnapshot(id: UUID(), name: "Bad", colorHex: "#FECACA", sortOrder: 1, shortcutKey: "2")
    private let neutral = CategorySnapshot(id: UUID(), name: "Neutral", colorHex: "#BFDBFE", sortOrder: 2, shortcutKey: "3")
    private let social = CategorySnapshot(id: UUID(), name: "Social", colorHex: "#FFE599", sortOrder: 3, shortcutKey: "4")

    func testDateTimeRangeAndNoteGrouping() {
        let d1 = DayKey(year: 2026, month: 12, day: 25) // Fri
        let d2 = DayKey(year: 2026, month: 12, day: 26) // Sat
        let entries = [
            EntrySnapshot(dayKey: d1, startMinute: 600, durationMinutes: 20, categoryID: bad.id, note: "rot"),
            EntrySnapshot(dayKey: d1, startMinute: 840, durationMinutes: 20, categoryID: good.id, note: "AtCoder"),
            EntrySnapshot(dayKey: d1, startMinute: 860, durationMinutes: 20, categoryID: good.id, note: "atcoder"),
            EntrySnapshot(dayKey: d1, startMinute: 1440, durationMinutes: 20, categoryID: bad.id, note: "youtube"),
            EntrySnapshot(dayKey: d2, startMinute: 900, durationMinutes: 20, categoryID: social.id, note: "call sammi"),
            EntrySnapshot(dayKey: d2, startMinute: 920, durationMinutes: 20, categoryID: neutral.id, note: "lunch")
        ]

        // Filter Fri only, 12:00..24:00 (720..1440) -> should get 2 atcoder slots only.
        let filter = AnalyticsFilter(
            startDay: d1,
            endDay: d2,
            timeStartMinute: 720,
            timeEndMinute: 1440,
            allowedWeekdays: AnalyticsFilter.weekdaysOnly
        )
        let report = AnalyticsEngine.compute(entries: entries, categories: [good, bad, neutral, social], filter: filter)
        XCTAssertEqual(report.totalMinutes, 40)
        XCTAssertEqual(report.activeDaysCount, 1)
        XCTAssertEqual(report.longestStreakMinutes, 40)
        XCTAssertEqual(report.categoryTotals.first?.name, "Good")
        XCTAssertEqual(report.topNotes.count, 1)
        XCTAssertEqual(report.topNotes.first?.minutes, 40)
    }

    func testDynamicCategoriesAndPastMidnightHourlyProfile() {
        let d1 = DayKey(year: 2026, month: 12, day: 27)
        let entries = [
            EntrySnapshot(dayKey: d1, startMinute: 1420, durationMinutes: 20, categoryID: social.id, note: "call sammi"),
            EntrySnapshot(dayKey: d1, startMinute: 1440, durationMinutes: 20, categoryID: bad.id, note: "youtube"),
            EntrySnapshot(dayKey: d1, startMinute: 1460, durationMinutes: 20, categoryID: bad.id, note: "youtube")
        ]
        let filter = AnalyticsFilter(startDay: d1, endDay: d1, timeStartMinute: 1380, timeEndMinute: 1500)
        let report = AnalyticsEngine.compute(entries: entries, categories: [good, bad, neutral, social], filter: filter)

        XCTAssertEqual(report.totalMinutes, 60)
        XCTAssertEqual(report.categoryTotals.count, 2)
        XCTAssertTrue(report.categoryTotals.contains(where: { $0.name == "Social" && $0.minutes == 20 }))
        XCTAssertTrue(report.hourlyProfile.contains(where: { $0.logicalHour == 24 && $0.minutes == 40 }))
        XCTAssertEqual(report.heatmapCells.count, 2)
    }
}
