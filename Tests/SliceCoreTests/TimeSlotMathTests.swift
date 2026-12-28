import XCTest
@testable import SliceCore

final class TimeSlotMathTests: XCTestCase {
    func testFormatMinuteStandardAndPastMidnight() {
        let morning = TimeSlotMath.formatMinute(480)
        XCTAssertEqual(morning.time, "08:00")
        XCTAssertFalse(morning.isNextDay)

        let midnight = TimeSlotMath.formatMinute(1440)
        XCTAssertEqual(midnight.time, "00:00")
        XCTAssertTrue(midnight.isNextDay)

        XCTAssertEqual(TimeSlotMath.formatCompact(1460), "00:20 +1")
        XCTAssertEqual(TimeSlotMath.formatRange(startMinute: 1420, durationMinutes: 20), "23:40–00:00 +1")
        XCTAssertEqual(TimeSlotMath.formatRange(startMinute: 1460, durationMinutes: 20), "00:20–00:40 +1")
    }

    func testSlotsForDayPastMidnight() {
        let slots = TimeSlotMath.slotsForDay(dayStartMinute: 480, dayEndMinute: 1560, intervalMinutes: 20)
        XCTAssertEqual(slots.first, 480)
        XCTAssertEqual(slots.last, 1540)
        XCTAssertEqual(slots.count, 54) // 18 hours * 3 slots/hour
        XCTAssertTrue(slots.contains(1440))
    }

    func testOverlapMinutes() {
        XCTAssertEqual(TimeSlotMath.overlapMinutes(entryStart: 480, entryDuration: 20, rangeStart: 480, rangeEnd: 540), 20)
        XCTAssertEqual(TimeSlotMath.overlapMinutes(entryStart: 530, entryDuration: 20, rangeStart: 540, rangeEnd: 600), 10)
        XCTAssertEqual(TimeSlotMath.overlapMinutes(entryStart: 600, entryDuration: 20, rangeStart: 480, rangeEnd: 540), 0)
        XCTAssertEqual(TimeSlotMath.overlapMinutes(entryStart: 1440, entryDuration: 20, rangeStart: 1440, rangeEnd: 1560), 20)
    }

    func testLogicalClockAttachesPastMidnightToPreviousDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let lateNight = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 0, minute: 35))!

        let slot = LogicalClock.currentSlot(
            now: lateNight,
            calendar: cal,
            dayStartMinute: 480,
            dayEndMinute: 1560,
            intervalMinutes: 20
        )
        XCTAssertEqual(slot.dayKey, DayKey(year: 2026, month: 12, day: 27))
        XCTAssertEqual(slot.startMinute, 1460) // 00:20 +1
    }

    func testLogicalClockRegularDaytime() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let afternoon = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 15, minute: 29))!

        let slot = LogicalClock.currentSlot(
            now: afternoon,
            calendar: cal,
            dayStartMinute: 480,
            dayEndMinute: 1560,
            intervalMinutes: 20
        )
        XCTAssertEqual(slot.dayKey, DayKey(year: 2026, month: 12, day: 27))
        XCTAssertEqual(slot.startMinute, 920) // 15:20
    }

    func testLogicalClockEndTimeBoundaries() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        func slot(day: Int, hour: Int, minute: Int) -> SlotAddress {
            let date = cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
            return LogicalClock.currentSlot(now: date, calendar: cal, dayStartMinute: 480, dayEndMinute: 1560, intervalMinutes: 20)
        }

        // 08:20 belongs to 08:00–08:20 (labeled 08:20); 08:21 advances to 08:20–08:40 (labeled 08:40).
        XCTAssertEqual(slot(day: 27, hour: 8, minute: 20), SlotAddress(dayKey: DayKey(year: 2026, month: 12, day: 27), startMinute: 480))
        XCTAssertEqual(slot(day: 27, hour: 8, minute: 21), SlotAddress(dayKey: DayKey(year: 2026, month: 12, day: 27), startMinute: 500))

        // 00:00 belongs to 23:40–00:00 on the previous logical day; 00:01 starts 00:00–00:20 +1.
        XCTAssertEqual(slot(day: 28, hour: 0, minute: 0), SlotAddress(dayKey: DayKey(year: 2026, month: 12, day: 27), startMinute: 1420))
        XCTAssertEqual(slot(day: 28, hour: 0, minute: 1), SlotAddress(dayKey: DayKey(year: 2026, month: 12, day: 27), startMinute: 1440))

        // 02:00 (exact dayEndMinute = 1560) stays on the final slot 01:40–02:00 +1.
        XCTAssertEqual(slot(day: 28, hour: 2, minute: 0), SlotAddress(dayKey: DayKey(year: 2026, month: 12, day: 27), startMinute: 1540))
    }

    func testStepSlotCrossesDayBoundaries() {
        let last = SlotAddress(dayKey: DayKey(year: 2026, month: 12, day: 27), startMinute: 1540)
        let next = LogicalClock.stepSlot(last, by: 1, dayStartMinute: 480, dayEndMinute: 1560, intervalMinutes: 20)
        XCTAssertEqual(next.dayKey, DayKey(year: 2026, month: 12, day: 28))
        XCTAssertEqual(next.startMinute, 480)

        let back = LogicalClock.stepSlot(next, by: -1, dayStartMinute: 480, dayEndMinute: 1560, intervalMinutes: 20)
        XCTAssertEqual(back, last)
    }

    func testDayKeyWeekAndMonthHelpers() {
        let sun = DayKey(year: 2026, month: 12, day: 27)
        XCTAssertEqual(sun.weekday, 1)
        XCTAssertEqual(sun.weekStart(weekStartsOnMonday: false), sun)
        XCTAssertEqual(sun.weekStart(weekStartsOnMonday: true), DayKey(year: 2026, month: 12, day: 21))
        XCTAssertEqual(sun.daysInWeek(weekStartsOnMonday: false).count, 7)
        XCTAssertEqual(DayKey(rawValue: "2026-02-30"), nil)
        XCTAssertEqual(DayKey(rawValue: "2026-02-29"), nil)
        XCTAssertEqual(DayKey(rawValue: "2024-02-29"), DayKey(year: 2024, month: 2, day: 29))
        XCTAssertEqual(DayKey(rawValue: "2026-12-27"), sun)
        XCTAssertEqual(sun.formattedMonthDay, "Dec 27")
        XCTAssertEqual(sun.formattedMedium, "Dec 27, 2026")
        XCTAssertEqual(sun.formattedLong, "Sunday, Dec 27, 2026")
        XCTAssertEqual(sun.formattedMonthYear, "December 2026")
        XCTAssertEqual(DayKey(year: 2026, month: 12, day: 28).weekday, 2)
        XCTAssertEqual(DayKey(year: 2026, month: 12, day: 26).weekday, 7)
    }
}
