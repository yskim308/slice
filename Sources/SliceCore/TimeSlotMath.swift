import Foundation

/// A discrete time slot belonging to a logical day.
/// `startMinute` is minutes since 00:00 of `dayKey` and may exceed 1439 (e.g., 1460 = 00:20 +1).
public struct SlotAddress: Sendable, Hashable, Comparable, Identifiable, Codable {
    public let dayKey: DayKey
    public let startMinute: Int

    public var id: String { "\(dayKey.rawValue)@\(startMinute)" }

    public init(dayKey: DayKey, startMinute: Int) {
        self.dayKey = dayKey
        self.startMinute = startMinute
    }

    public static func < (lhs: SlotAddress, rhs: SlotAddress) -> Bool {
        if lhs.dayKey != rhs.dayKey { return lhs.dayKey < rhs.dayKey }
        return lhs.startMinute < rhs.startMinute
    }
}

public enum TimeSlotMath {
    /// Formats a logical minute into ("HH:MM", isNextDay).
    /// Example: 480 -> ("08:00", false), 1440 -> ("00:00", true), 1500 -> ("01:00", true).
    public static func formatMinute(_ minute: Int) -> (time: String, isNextDay: Bool) {
        let isNextDay = minute >= 1440
        let normalized = ((minute % 1440) + 1440) % 1440
        let h = normalized / 60
        let m = normalized % 60
        return (String(format: "%02d:%02d", h, m), isNextDay)
    }

    /// Formats a logical minute compactly, appending " +1" for past-midnight times.
    public static func formatCompact(_ minute: Int) -> String {
        let (time, nextDay) = formatMinute(minute)
        return nextDay ? "\(time) +1" : time
    }

    /// Formats a slot range, e.g., "14:00–14:20" or "23:40–00:00 +1" or "00:20–00:40 +1".
    public static func formatRange(startMinute: Int, durationMinutes: Int) -> String {
        let endMinute = startMinute + durationMinutes
        let start = formatMinute(startMinute)
        let end = formatMinute(endMinute)
        if start.isNextDay {
            return "\(start.time)–\(end.time) +1"
        } else if end.isNextDay {
            return "\(start.time)–\(end.time) +1"
        } else {
            return "\(start.time)–\(end.time)"
        }
    }

    /// Generates discrete slot start minutes covering `[dayStartMinute, dayEndMinute)`.
    public static func slotsForDay(
        dayStartMinute: Int,
        dayEndMinute: Int,
        intervalMinutes: Int
    ) -> [Int] {
        let step = max(1, intervalMinutes)
        guard dayEndMinute > dayStartMinute else { return [] }
        var slots: [Int] = []
        var cursor = dayStartMinute
        while cursor < dayEndMinute {
            slots.append(cursor)
            cursor += step
        }
        return slots
    }

    /// Exact overlap in minutes between `[entryStart, entryStart + entryDuration)` and `[rangeStart, rangeEnd)`.
    public static func overlapMinutes(
        entryStart: Int,
        entryDuration: Int,
        rangeStart: Int,
        rangeEnd: Int
    ) -> Int {
        guard entryDuration > 0, rangeEnd > rangeStart else { return 0 }
        let start = max(entryStart, rangeStart)
        let end = min(entryStart + entryDuration, rangeEnd)
        return max(0, end - start)
    }

    /// Formats a duration in minutes into a concise human string like "2h 20m", "40m", or "0m".
    public static func formatDuration(minutes: Int) -> String {
        if minutes <= 0 { return "0m" }
        let h = minutes / 60
        let m = minutes % 60
        if h > 0 && m > 0 {
            return "\(h)h \(m)m"
        } else if h > 0 {
            return "\(h)h"
        } else {
            return "\(m)m"
        }
    }

    /// Formats hours as one decimal place (e.g., "3.3h").
    public static func formatHours(minutes: Int) -> String {
        String(format: "%.1fh", Double(minutes) / 60.0)
    }

    /// Snaps a minute value to the nearest interval within `[minMinute, maxMinute]`.
    public static func snap(
        _ minute: Int,
        intervalMinutes: Int,
        minMinute: Int,
        maxMinute: Int
    ) -> Int {
        let step = max(1, intervalMinutes)
        let clamped = max(minMinute, min(maxMinute, minute))
        let offset = clamped - minMinute
        let roundedSteps = Int((Double(offset) / Double(step)).rounded())
        let snapped = minMinute + roundedSteps * step
        return max(minMinute, min(maxMinute, snapped))
    }

    /// Parses "HH:MM" into minutes since midnight. Supports "24:00" -> 1440.
    public static func parseTimeHHMM(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":")
        guard parts.count >= 2,
              let h = Int(parts[0]),
              let m = Int(parts[1]),
              (0...24).contains(h),
              (0...59).contains(m) else {
            return nil
        }
        if h == 24 && m > 0 { return nil }
        return h * 60 + m
    }
}

public enum LogicalClock {
    /// Maps a wall-clock `Date` to the logical `SlotAddress` using `(start, end]` slice semantics
    /// (e.g., `08:20` maps to `08:00–08:20`, while `08:21` advances to `08:20–08:40`).
    /// Late-night times past midnight attach to the previous logical day when `dayEndMinute > 1440`.
    public static func currentSlot(
        now: Date = Date(),
        calendar: Calendar = .current,
        dayStartMinute: Int,
        dayEndMinute: Int,
        intervalMinutes: Int
    ) -> SlotAddress {
        let step = max(1, intervalMinutes)
        let comps = calendar.dateComponents([.hour, .minute], from: now)
        let wallMinute = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let wallDay = DayKey(date: now, calendar: calendar)
        let slots = TimeSlotMath.slotsForDay(
            dayStartMinute: dayStartMinute,
            dayEndMinute: dayEndMinute,
            intervalMinutes: step
        )
        let firstSlot = slots.first ?? dayStartMinute
        let lastSlot = slots.last ?? max(dayStartMinute, dayEndMinute - step)

        // Check if current wall time belongs to previous logical day's past-midnight tail.
        if wallMinute <= dayStartMinute && dayEndMinute > 1440 {
            let extended = wallMinute + 1440
            if extended <= dayEndMinute {
                let aligned = floorSlot(extended - 1, dayStartMinute: dayStartMinute, intervalMinutes: step)
                return SlotAddress(
                    dayKey: wallDay.addingDays(-1),
                    startMinute: max(firstSlot, min(lastSlot, aligned))
                )
            }
        }

        if wallMinute <= dayStartMinute {
            return SlotAddress(dayKey: wallDay, startMinute: firstSlot)
        }
        if wallMinute > dayEndMinute {
            return SlotAddress(dayKey: wallDay, startMinute: lastSlot)
        }

        let aligned = floorSlot(wallMinute - 1, dayStartMinute: dayStartMinute, intervalMinutes: step)
        return SlotAddress(
            dayKey: wallDay,
            startMinute: max(firstSlot, min(lastSlot, aligned))
        )
    }

    /// Steps a `SlotAddress` forward or backward across logical day boundaries.
    public static func stepSlot(
        _ slot: SlotAddress,
        by delta: Int,
        dayStartMinute: Int,
        dayEndMinute: Int,
        intervalMinutes: Int
    ) -> SlotAddress {
        let slots = TimeSlotMath.slotsForDay(
            dayStartMinute: dayStartMinute,
            dayEndMinute: dayEndMinute,
            intervalMinutes: intervalMinutes
        )
        guard !slots.isEmpty else { return slot }

        var day = slot.dayKey
        var idx: Int
        if let exact = slots.firstIndex(of: slot.startMinute) {
            idx = exact
        } else {
            idx = slots.enumerated().min(by: {
                abs($0.element - slot.startMinute) < abs($1.element - slot.startMinute)
            })?.offset ?? 0
        }

        idx += delta
        let count = slots.count
        while idx < 0 {
            idx += count
            day = day.addingDays(-1)
        }
        while idx >= count {
            idx -= count
            day = day.addingDays(1)
        }
        return SlotAddress(dayKey: day, startMinute: slots[idx])
    }

    private static func floorSlot(_ minute: Int, dayStartMinute: Int, intervalMinutes: Int) -> Int {
        let offset = minute - dayStartMinute
        let index = Int(floor(Double(offset) / Double(intervalMinutes)))
        return dayStartMinute + index * intervalMinutes
    }
}
