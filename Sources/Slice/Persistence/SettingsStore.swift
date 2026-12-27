import Foundation
import Observation
import SliceCore

@MainActor
@Observable
final class SettingsStore {
    static let intervalOptions: [Int] = [10, 15, 20, 30, 60]

    private let defaults: UserDefaults

    var intervalMinutes: Int {
        didSet {
            let clamped = SettingsStore.intervalOptions.contains(intervalMinutes) ? intervalMinutes : 20
            if clamped != intervalMinutes { intervalMinutes = clamped }
            defaults.set(intervalMinutes, forKey: Keys.intervalMinutes)
        }
    }

    /// Logical day start in minutes since midnight (default 480 = 08:00).
    var dayStartMinute: Int {
        didSet {
            let clamped = max(0, min(1080, dayStartMinute))
            if clamped != dayStartMinute { dayStartMinute = clamped }
            if dayEndMinute <= dayStartMinute + 60 {
                dayEndMinute = dayStartMinute + 60
            }
            defaults.set(dayStartMinute, forKey: Keys.dayStartMinute)
        }
    }

    /// Logical day end in minutes since midnight (may exceed 1440 for past-midnight support; default 1560 = 02:00 +1).
    var dayEndMinute: Int {
        didSet {
            let clamped = max(dayStartMinute + 60, min(1800, dayEndMinute)) // up to 06:00 +1
            if clamped != dayEndMinute { dayEndMinute = clamped }
            defaults.set(dayEndMinute, forKey: Keys.dayEndMinute)
        }
    }

    var weekStartsOnMonday: Bool {
        didSet { defaults.set(weekStartsOnMonday, forKey: Keys.weekStartsOnMonday) }
    }

    var showMenuBarSlotLabel: Bool {
        didSet { defaults.set(showMenuBarSlotLabel, forKey: Keys.showMenuBarSlotLabel) }
    }

    var showUnloggedDot: Bool {
        didSet { defaults.set(showUnloggedDot, forKey: Keys.showUnloggedDot) }
    }

    private enum Keys {
        static let intervalMinutes = "slice.intervalMinutes"
        static let dayStartMinute = "slice.dayStartMinute"
        static let dayEndMinute = "slice.dayEndMinute"
        static let weekStartsOnMonday = "slice.weekStartsOnMonday"
        static let showMenuBarSlotLabel = "slice.showMenuBarSlotLabel"
        static let showUnloggedDot = "slice.showUnloggedDot"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedInterval = defaults.integer(forKey: Keys.intervalMinutes)
        self.intervalMinutes = SettingsStore.intervalOptions.contains(storedInterval) ? storedInterval : 20

        if defaults.object(forKey: Keys.dayStartMinute) != nil {
            self.dayStartMinute = defaults.integer(forKey: Keys.dayStartMinute)
        } else {
            self.dayStartMinute = 480 // 08:00
        }

        if defaults.object(forKey: Keys.dayEndMinute) != nil {
            self.dayEndMinute = defaults.integer(forKey: Keys.dayEndMinute)
        } else {
            self.dayEndMinute = 1560 // 02:00 +1
        }

        self.weekStartsOnMonday = defaults.bool(forKey: Keys.weekStartsOnMonday)

        if defaults.object(forKey: Keys.showMenuBarSlotLabel) != nil {
            self.showMenuBarSlotLabel = defaults.bool(forKey: Keys.showMenuBarSlotLabel)
        } else {
            self.showMenuBarSlotLabel = true
        }

        if defaults.object(forKey: Keys.showUnloggedDot) != nil {
            self.showUnloggedDot = defaults.bool(forKey: Keys.showUnloggedDot)
        } else {
            self.showUnloggedDot = true
        }
    }

    var slotsForDay: [Int] {
        TimeSlotMath.slotsForDay(
            dayStartMinute: dayStartMinute,
            dayEndMinute: dayEndMinute,
            intervalMinutes: intervalMinutes
        )
    }

    func currentLogicalSlot(now: Date = Date()) -> SlotAddress {
        LogicalClock.currentSlot(
            now: now,
            dayStartMinute: dayStartMinute,
            dayEndMinute: dayEndMinute,
            intervalMinutes: intervalMinutes
        )
    }
}
