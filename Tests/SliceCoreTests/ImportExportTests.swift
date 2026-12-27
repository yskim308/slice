import XCTest
@testable import SliceCore

final class ImportExportTests: XCTestCase {
    func testWeeklySheetCSVParser() {
        let csv = """
        Time,Sun,Sun Note,Mon,Mon Note,Tue,Tue Note,Wed,Wed Note,Thu,Thu Note,Fri,Fri Note,Sat,Sat Note,,Interval (min),20
        Start Time,08:00,,08:00,,08:00,,08:00,,08:00,,08:00,,08:00,,,
        End Time,23:40,,23:40,,23:40,,23:40,,23:40,,23:40,,23:40,,,
        11:40,Good,read,,,,,,,,,,,,,
        12:00,Good,atcoder,,,,,,,,,social,call sammi,,,,
        23:40,Bad,youtube,,,,,,,,,,,,,
        00:00,Bad,rot,,,,,,,,,,,,,
        """

        let start = DayKey(year: 2026, month: 12, day: 27)
        let result = ImportExportEngine.parseWeeklySheetCSV(csv, weekStartDay: start)

        XCTAssertEqual(result.detectedIntervalMinutes, 20)
        XCTAssertEqual(result.rows.count, 5)
        XCTAssertEqual(result.discoveredCategories, ["Good", "social", "Bad"])

        let overnight = result.rows.first(where: { $0.note == "rot" })
        XCTAssertEqual(overnight?.startMinute, 1440)
        XCTAssertEqual(overnight?.dayKey, start)

        let fri = result.rows.first(where: { $0.categoryName == "social" })
        XCTAssertEqual(fri?.dayKey, DayKey(year: 2027, month: 1, day: 1))
    }

    func testInferWeekStartDayFromFilename() {
        let inferred = ImportExportEngine.inferWeekStartDay(from: "261227-270102.csv")
        XCTAssertEqual(inferred, DayKey(year: 2026, month: 12, day: 27))
    }

    func testTidyCSVAndJSONRoundTrip() throws {
        let cat = CategorySnapshot(id: UUID(), name: "Good", colorHex: "#BBF7D0", sortOrder: 0, shortcutKey: "1")
        let entry = EntrySnapshot(
            dayKey: DayKey(year: 2026, month: 12, day: 27),
            startMinute: 1460,
            durationMinutes: 20,
            categoryID: cat.id,
            note: "deep work, swift"
        )

        let csv = ImportExportEngine.exportTidyCSV(entries: [entry], categories: [cat])
        let parsed = ImportExportEngine.parseTidyCSV(csv)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].startMinute, 1460)
        XCTAssertEqual(parsed[0].categoryName, "Good")
        XCTAssertEqual(parsed[0].note, "deep work, swift")

        let data = try ImportExportEngine.encodeBackup(categories: [cat], entries: [entry])
        let decoded = try ImportExportEngine.decodeBackup(data)
        XCTAssertEqual(decoded.categories.count, 1)
        XCTAssertEqual(decoded.entries.first?.startMinute, 1460)
    }
}
