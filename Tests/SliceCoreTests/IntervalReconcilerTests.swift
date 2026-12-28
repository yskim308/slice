import XCTest
@testable import SliceCore

final class IntervalReconcilerTests: XCTestCase {
    private let good = UUID()
    private let bad = UUID()
    private let social = UUID()
    private let day = DayKey(year: 2026, month: 12, day: 27)

    func testPaint30Over20ClipsAndReplacesWithoutOverlap() {
        let existing = [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "atcoder"),
            IntervalRecord(startMinute: 500, durationMinutes: 20, categoryID: good, note: "atcoder"),
            IntervalRecord(startMinute: 520, durationMinutes: 20, categoryID: bad, note: "rot")
        ]

        // Paint 08:30–09:00 (510, dur 30) with Social.
        let result = IntervalReconciler.reconcileUpsert(
            existing: existing,
            targetStart: 510,
            targetDuration: 30,
            categoryID: social,
            note: nil,
            updateCategory: true,
            updateNote: false
        )

        XCTAssertEqual(result, [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "atcoder"),
            IntervalRecord(startMinute: 500, durationMinutes: 10, categoryID: good, note: "atcoder"),
            IntervalRecord(startMinute: 510, durationMinutes: 30, categoryID: social, note: "")
        ])
        XCTAssertEqual(result.reduce(0) { $0 + $1.durationMinutes }, 60)
    }

    func testPaint20Inside60SplitsIntoThreeIntervals() {
        let existing = [
            IntervalRecord(startMinute: 480, durationMinutes: 60, categoryID: good, note: "project")
        ]

        let result = IntervalReconciler.reconcileUpsert(
            existing: existing,
            targetStart: 500,
            targetDuration: 20,
            categoryID: bad,
            note: nil,
            updateCategory: true,
            updateNote: false
        )

        XCTAssertEqual(result, [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "project"),
            IntervalRecord(startMinute: 500, durationMinutes: 20, categoryID: bad, note: ""),
            IntervalRecord(startMinute: 520, durationMinutes: 20, categoryID: good, note: "project")
        ])
    }

    func testExactBoundsPreservesUntouchedField() {
        let existing = [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "atcoder")
        ]

        let reCat = IntervalReconciler.reconcileUpsert(
            existing: existing,
            targetStart: 480,
            targetDuration: 20,
            categoryID: social,
            note: nil,
            updateCategory: true,
            updateNote: false
        )
        XCTAssertEqual(reCat, [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: social, note: "atcoder")
        ])

        let reNote = IntervalReconciler.reconcileUpsert(
            existing: reCat,
            targetStart: 480,
            targetDuration: 20,
            categoryID: nil,
            note: "call sammi",
            updateCategory: false,
            updateNote: true
        )
        XCTAssertEqual(reNote, [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: social, note: "call sammi")
        ])
    }

    func testPartialClearTrimsOverlappingEntries() {
        let existing = [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "a"),
            IntervalRecord(startMinute: 500, durationMinutes: 20, categoryID: good, note: "b"),
            IntervalRecord(startMinute: 520, durationMinutes: 20, categoryID: bad, note: "c")
        ]

        let cleared = IntervalReconciler.reconcileClear(
            existing: existing,
            targetStart: 490,
            targetDuration: 40 // 08:10–08:50
        )

        XCTAssertEqual(cleared, [
            IntervalRecord(startMinute: 480, durationMinutes: 10, categoryID: good, note: "a"),
            IntervalRecord(startMinute: 530, durationMinutes: 10, categoryID: bad, note: "c")
        ])
    }

    func testDiffChangesRoundTripsUndoAndRedo() {
        let before = [
            IntervalRecord(startMinute: 500, durationMinutes: 20, categoryID: good, note: "atcoder"),
            IntervalRecord(startMinute: 520, durationMinutes: 20, categoryID: bad, note: "rot")
        ]
        let after = IntervalReconciler.reconcileUpsert(
            existing: before,
            targetStart: 510,
            targetDuration: 30,
            categoryID: social,
            note: nil,
            updateCategory: true,
            updateNote: false
        )

        let changes = IntervalReconciler.diffChanges(dayKey: day, before: before, after: after)
        XCTAssertEqual(changes.count, 3)

        // Apply before states back onto after map -> matches before exactly.
        var simulated = Dictionary(uniqueKeysWithValues: after.map { ($0.startMinute, $0.slotState) })
        for change in changes {
            simulated[change.address.startMinute] = change.before
        }
        let restored = Dictionary(uniqueKeysWithValues: before.map { ($0.startMinute, $0.slotState) })
        XCTAssertEqual(simulated, restored)
    }

    func testFillDownSingleCellCopiesFromAbove() {
        let existing = [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "atcoder")
        ]
        let result = IntervalReconciler.reconcileFillDown(
            existing: existing,
            selectedStarts: [500],
            durationMinutes: 20
        )
        XCTAssertEqual(result, [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "atcoder"),
            IntervalRecord(startMinute: 500, durationMinutes: 20, categoryID: good, note: "atcoder")
        ])
    }

    func testFillDownMultiRowCopiesTopCellDown() {
        let existing = [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "project"),
            IntervalRecord(startMinute: 520, durationMinutes: 20, categoryID: bad, note: "rot")
        ]
        let result = IntervalReconciler.reconcileFillDown(
            existing: existing,
            selectedStarts: [480, 500, 520],
            durationMinutes: 20
        )
        XCTAssertEqual(result, [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "project"),
            IntervalRecord(startMinute: 500, durationMinutes: 20, categoryID: good, note: "project"),
            IntervalRecord(startMinute: 520, durationMinutes: 20, categoryID: good, note: "project")
        ])
    }

    func testFillDownFromEmptyTopCellClearsBelow() {
        let existing = [
            IntervalRecord(startMinute: 500, durationMinutes: 20, categoryID: bad, note: "rot"),
            IntervalRecord(startMinute: 520, durationMinutes: 20, categoryID: bad, note: "youtube")
        ]
        let result = IntervalReconciler.reconcileFillDown(
            existing: existing,
            selectedStarts: [480, 500, 520],
            durationMinutes: 20
        )
        XCTAssertEqual(result, [])
    }

    func testRepeatFillSingleSourceRepeatsDown() {
        let existing = [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "deep work")
        ]
        let result = IntervalReconciler.reconcileRepeatFill(
            existing: existing,
            sourceStarts: [480],
            targetStarts: [500, 520, 540],
            durationMinutes: 20
        )
        XCTAssertEqual(result, [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "deep work"),
            IntervalRecord(startMinute: 500, durationMinutes: 20, categoryID: good, note: "deep work"),
            IntervalRecord(startMinute: 520, durationMinutes: 20, categoryID: good, note: "deep work"),
            IntervalRecord(startMinute: 540, durationMinutes: 20, categoryID: good, note: "deep work")
        ])
    }

    func testRepeatFillMultiRowPatternCyclesDown() {
        let existing = [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "focus"),
            IntervalRecord(startMinute: 500, durationMinutes: 20, categoryID: social, note: "break")
        ]
        let result = IntervalReconciler.reconcileRepeatFill(
            existing: existing,
            sourceStarts: [480, 500],
            targetStarts: [520, 540, 560],
            durationMinutes: 20
        )
        XCTAssertEqual(result, [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "focus"),
            IntervalRecord(startMinute: 500, durationMinutes: 20, categoryID: social, note: "break"),
            IntervalRecord(startMinute: 520, durationMinutes: 20, categoryID: good, note: "focus"),
            IntervalRecord(startMinute: 540, durationMinutes: 20, categoryID: social, note: "break"),
            IntervalRecord(startMinute: 560, durationMinutes: 20, categoryID: good, note: "focus")
        ])
    }

    func testRepeatFillPatternWithEmptySlotClearsTargets() {
        let existing = [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "focus"),
            IntervalRecord(startMinute: 520, durationMinutes: 20, categoryID: bad, note: "old1"),
            IntervalRecord(startMinute: 540, durationMinutes: 20, categoryID: bad, note: "old2")
        ]
        let result = IntervalReconciler.reconcileRepeatFill(
            existing: existing,
            sourceStarts: [480, 500],
            targetStarts: [520, 540],
            durationMinutes: 20
        )
        XCTAssertEqual(result, [
            IntervalRecord(startMinute: 480, durationMinutes: 20, categoryID: good, note: "focus"),
            IntervalRecord(startMinute: 520, durationMinutes: 20, categoryID: good, note: "focus")
        ])
    }
}
