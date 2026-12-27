import XCTest
@testable import SliceCore

final class NoteSuggestionTests: XCTestCase {
    func testSuggestionsPrioritizePrefixFrequencyAndCategory() {
        let goodID = UUID()
        let badID = UUID()
        let d1 = DayKey(year: 2026, month: 12, day: 25)
        let d2 = DayKey(year: 2026, month: 12, day: 26)

        let entries = [
            EntrySnapshot(dayKey: d1, startMinute: 600, durationMinutes: 20, categoryID: goodID, note: "atcoder"),
            EntrySnapshot(dayKey: d1, startMinute: 620, durationMinutes: 20, categoryID: goodID, note: "atcoder"),
            EntrySnapshot(dayKey: d2, startMinute: 640, durationMinutes: 20, categoryID: goodID, note: "AtCoder"),
            EntrySnapshot(dayKey: d1, startMinute: 700, durationMinutes: 20, categoryID: badID, note: "rot"),
            EntrySnapshot(dayKey: d2, startMinute: 720, durationMinutes: 20, categoryID: goodID, note: "math reading")
        ]

        let prefixMatches = NoteSuggestionEngine.suggest(query: "at", preferredCategoryID: nil, entries: entries)
        XCTAssertEqual(prefixMatches.first?.text, "atcoder")
        XCTAssertEqual(prefixMatches.first?.primaryCategoryID, goodID)
        XCTAssertEqual(prefixMatches.first?.count, 3)

        let all = NoteSuggestionEngine.suggest(query: "", preferredCategoryID: badID, entries: entries)
        XCTAssertEqual(all.first?.text, "rot")
    }
}
