import XCTest
@testable import SliceCore

final class SlotUndoStackTests: XCTestCase {
    private let d1 = DayKey(year: 2026, month: 12, day: 27)

    func testRecordUndoAndRedoMultiSlotPaint() {
        var stack = SlotUndoStack()
        XCTAssertFalse(stack.canUndo)
        XCTAssertFalse(stack.canRedo)

        let goodID = UUID()
        let badID = UUID()
        let s1 = SlotAddress(dayKey: d1, startMinute: 480)
        let s2 = SlotAddress(dayKey: d1, startMinute: 500)

        let cmd = SlotEditCommand(
            actionName: "Paint Slots",
            changes: [
                SlotChange(
                    address: s1,
                    before: nil,
                    after: SlotState(durationMinutes: 20, categoryID: goodID, note: "")
                ),
                SlotChange(
                    address: s2,
                    before: SlotState(durationMinutes: 20, categoryID: badID, note: "rot"),
                    after: SlotState(durationMinutes: 20, categoryID: goodID, note: "rot")
                )
            ]
        )

        stack.record(cmd)
        XCTAssertTrue(stack.canUndo)
        XCTAssertFalse(stack.canRedo)
        XCTAssertEqual(stack.undoActionName, "Paint Slots")

        let undone = stack.popUndo()
        XCTAssertEqual(undone, cmd)
        XCTAssertFalse(stack.canUndo)
        XCTAssertTrue(stack.canRedo)
        XCTAssertEqual(stack.redoActionName, "Paint Slots")

        let redone = stack.popRedo()
        XCTAssertEqual(redone, cmd)
        XCTAssertTrue(stack.canUndo)
        XCTAssertFalse(stack.canRedo)
    }

    func testIgnoresNoOpCommand() {
        var stack = SlotUndoStack()
        stack.record(SlotEditCommand(actionName: "Paint Slots", changes: []))
        XCTAssertFalse(stack.canUndo)
        XCTAssertNil(stack.undoActionName)
    }

    func testNewEditClearsRedoStack() {
        var stack = SlotUndoStack()
        let addr = SlotAddress(dayKey: d1, startMinute: 600)
        let catID = UUID()

        stack.record(SlotEditCommand(
            actionName: "First",
            changes: [SlotChange(address: addr, before: nil, after: SlotState(durationMinutes: 20, categoryID: catID, note: ""))]
        ))
        _ = stack.popUndo()
        XCTAssertTrue(stack.canRedo)

        stack.record(SlotEditCommand(
            actionName: "Second",
            changes: [SlotChange(address: addr, before: nil, after: SlotState(durationMinutes: 20, categoryID: catID, note: "work"))]
        ))
        XCTAssertFalse(stack.canRedo)
        XCTAssertEqual(stack.undoActionName, "Second")
    }

    func testMaxDepthEnforced() {
        var stack = SlotUndoStack(maxDepth: 3)
        let catID = UUID()
        for i in 0..<5 {
            let addr = SlotAddress(dayKey: d1, startMinute: 480 + i * 20)
            stack.record(SlotEditCommand(
                actionName: "Paint \(i)",
                changes: [SlotChange(address: addr, before: nil, after: SlotState(durationMinutes: 20, categoryID: catID, note: ""))]
            ))
        }
        XCTAssertEqual(stack.undoCount, 3)
        XCTAssertEqual(stack.popUndo()?.actionName, "Paint 4")
        XCTAssertEqual(stack.popUndo()?.actionName, "Paint 3")
        XCTAssertEqual(stack.popUndo()?.actionName, "Paint 2")
        XCTAssertNil(stack.popUndo())
    }
}
