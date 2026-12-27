import Foundation

/// Calendar-day identifier independent of timezone shifts and DST transitions.
/// Format: "YYYY-MM-DD".
public struct DayKey: Sendable, Hashable, Comparable, Codable, CustomStringConvertible, Identifiable {
    public let year: Int
    public let month: Int
    public let day: Int

    public var id: String { rawValue }

    public var rawValue: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public var description: String { rawValue }

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init?(rawValue: String) {
        let parts = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]),
              (1...12).contains(m),
              (1...31).contains(d) else {
            return nil
        }
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        let cal = DayKey.gregorianCalendar
        guard let date = cal.date(from: comps) else { return nil }
        let normalized = cal.dateComponents([.year, .month, .day], from: date)
        guard normalized.year == y, normalized.month == m, normalized.day == d else {
            return nil
        }
        self.year = y
        self.month = m
        self.day = d
    }

    public init(date: Date, calendar: Calendar = .current) {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        self.year = comps.year ?? 2000
        self.month = comps.month ?? 1
        self.day = comps.day ?? 1
    }

    public static func today(calendar: Calendar = .current) -> DayKey {
        DayKey(date: Date(), calendar: calendar)
    }

    public static func < (lhs: DayKey, rhs: DayKey) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        return lhs.day < rhs.day
    }

    /// Converts to noon local time to safely avoid DST midnight edge cases.
    public func toDate(calendar: Calendar = .current) -> Date {
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = 12
        comps.minute = 0
        comps.second = 0
        return calendar.date(from: comps) ?? Date()
    }

    public func addingDays(_ delta: Int) -> DayKey {
        let cal = DayKey.gregorianCalendar
        let base = toDate(calendar: cal)
        let shifted = cal.date(byAdding: .day, value: delta, to: base) ?? base
        return DayKey(date: shifted, calendar: cal)
    }

    public func addingMonths(_ delta: Int) -> DayKey {
        let cal = DayKey.gregorianCalendar
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = 1
        comps.hour = 12
        let base = cal.date(from: comps) ?? Date()
        let shifted = cal.date(byAdding: .month, value: delta, to: base) ?? base
        return DayKey(date: shifted, calendar: cal)
    }

    public func daysUntil(_ other: DayKey) -> Int {
        let cal = DayKey.gregorianCalendar
        let a = toDate(calendar: cal)
        let b = other.toDate(calendar: cal)
        return cal.dateComponents([.day], from: a, to: b).day ?? 0
    }

    /// 1 = Sunday, 2 = Monday, ..., 7 = Saturday.
    public var weekday: Int {
        DayKey.gregorianCalendar.component(.weekday, from: toDate(calendar: DayKey.gregorianCalendar))
    }

    public var weekdayShort: String {
        switch weekday {
        case 1: return "Sun"
        case 2: return "Mon"
        case 3: return "Tue"
        case 4: return "Wed"
        case 5: return "Thu"
        case 6: return "Fri"
        case 7: return "Sat"
        default: return "?"
        }
    }

    public var weekdayInitial: String {
        switch weekday {
        case 1: return "S"
        case 2: return "M"
        case 3: return "T"
        case 4: return "W"
        case 5: return "T"
        case 6: return "F"
        case 7: return "S"
        default: return "?"
        }
    }

    public func weekStart(weekStartsOnMonday: Bool) -> DayKey {
        let wd = weekday // 1=Sun..7=Sat
        let offset = weekStartsOnMonday ? ((wd + 5) % 7) : (wd - 1)
        return addingDays(-offset)
    }

    public func daysInWeek(weekStartsOnMonday: Bool) -> [DayKey] {
        let start = weekStart(weekStartsOnMonday: weekStartsOnMonday)
        return (0..<7).map { start.addingDays($0) }
    }

    public func monthStart() -> DayKey {
        DayKey(year: year, month: month, day: 1)
    }

    public func monthEnd() -> DayKey {
        let nextMonth = monthStart().addingMonths(1)
        return nextMonth.addingDays(-1)
    }

    public func monthDays() -> [DayKey] {
        let start = monthStart()
        let end = monthEnd()
        let count = start.daysUntil(end) + 1
        return (0..<count).map { start.addingDays($0) }
    }

    /// Full calendar grid (multiple of 7 days) covering the month.
    public func monthGridDays(weekStartsOnMonday: Bool) -> [DayKey] {
        let first = monthStart().weekStart(weekStartsOnMonday: weekStartsOnMonday)
        let last = monthEnd()
        let lastWeekStart = last.weekStart(weekStartsOnMonday: weekStartsOnMonday)
        let lastGridDay = lastWeekStart.addingDays(6)
        let total = first.daysUntil(lastGridDay) + 1
        return (0..<total).map { first.addingDays($0) }
    }

    public func quarterStart() -> DayKey {
        let qMonth = ((month - 1) / 3) * 3 + 1
        return DayKey(year: year, month: qMonth, day: 1)
    }

    public func quarterEnd() -> DayKey {
        let nextQ = quarterStart().addingMonths(3)
        return nextQ.addingDays(-1)
    }

    public static func enumerate(from start: DayKey, to end: DayKey) -> [DayKey] {
        guard start <= end else { return [] }
        let count = start.daysUntil(end)
        return (0...count).map { start.addingDays($0) }
    }

    public var formattedShort: String {
        "\(weekdayShort) \(day)"
    }

    public var formattedMonthDay: String {
        let df = DateFormatter()
        df.calendar = DayKey.gregorianCalendar
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MMM d"
        return df.string(from: toDate(calendar: DayKey.gregorianCalendar))
    }

    public var formattedMedium: String {
        let df = DateFormatter()
        df.calendar = DayKey.gregorianCalendar
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MMM d, yyyy"
        return df.string(from: toDate(calendar: DayKey.gregorianCalendar))
    }

    public var formattedLong: String {
        let df = DateFormatter()
        df.calendar = DayKey.gregorianCalendar
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEEE, MMM d, yyyy"
        return df.string(from: toDate(calendar: DayKey.gregorianCalendar))
    }

    public var formattedMonthYear: String {
        let df = DateFormatter()
        df.calendar = DayKey.gregorianCalendar
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MMMM yyyy"
        return df.string(from: toDate(calendar: DayKey.gregorianCalendar))
    }

    public var formattedWeekCode: String {
        String(format: "%02d%02d%02d", year % 100, month, day)
    }

    private static let gregorianCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return cal
    }()
}
