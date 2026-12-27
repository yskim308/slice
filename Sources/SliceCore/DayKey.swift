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

    /// Pure-integer Gregorian validation — zero `Calendar` allocations.
    public init?(rawValue: String) {
        let utf8 = rawValue.utf8
        // Fast path for exact "YYYY-MM-DD" (length 10, no surrounding whitespace).
        if utf8.count == 10 {
            let bytes = Array(utf8)
            if bytes[4] == 45 && bytes[7] == 45,
               let y = DayKey.parseDigits(bytes[0], bytes[1], bytes[2], bytes[3]),
               let m = DayKey.parseTwoDigits(bytes[5], bytes[6]),
               let d = DayKey.parseTwoDigits(bytes[8], bytes[9]),
               (1...12).contains(m),
               d >= 1 && d <= DayKey.daysInMonth(year: y, month: m) {
                self.year = y
                self.month = m
                self.day = d
                return
            }
        }

        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]),
              let m = Int(parts[1]),
              let d = Int(parts[2]),
              (1...12).contains(m),
              d >= 1 && d <= DayKey.daysInMonth(year: y, month: m) else {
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

    /// 1 = Sunday, 2 = Monday, ..., 7 = Saturday (Tomohiko Sakamoto's algorithm).
    public var weekday: Int {
        let offsets = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4]
        var y = year
        if month < 3 {
            y -= 1
        }
        let dow0 = (y + y / 4 - y / 100 + y / 400 + offsets[month - 1] + day) % 7
        return ((dow0 + 7) % 7) + 1
    }

    public var weekdayShort: String {
        DayKey.weekdayShortNames[weekday]
    }

    public var weekdayLong: String {
        DayKey.weekdayLongNames[weekday]
    }

    public var weekdayInitial: String {
        DayKey.weekdayInitials[weekday]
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
        DayKey(year: year, month: month, day: DayKey.daysInMonth(year: year, month: month))
    }

    public func monthDays() -> [DayKey] {
        let maxDay = DayKey.daysInMonth(year: year, month: month)
        return (1...maxDay).map { DayKey(year: year, month: month, day: $0) }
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
        "\(DayKey.monthShortNames[month]) \(day)"
    }

    public var formattedMedium: String {
        "\(DayKey.monthShortNames[month]) \(day), \(year)"
    }

    public var formattedLong: String {
        "\(weekdayLong), \(DayKey.monthShortNames[month]) \(day), \(year)"
    }

    public var formattedMonthYear: String {
        "\(DayKey.monthLongNames[month]) \(year)"
    }

    public var formattedWeekCode: String {
        String(format: "%02d%02d%02d", year % 100, month, day)
    }

    // MARK: - Pure-Integer Helpers

    public static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
    }

    public static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return isLeapYear(year) ? 29 : 28
        default: return 0
        }
    }

    private static func parseTwoDigits(_ a: UInt8, _ b: UInt8) -> Int? {
        guard a >= 48 && a <= 57 && b >= 48 && b <= 57 else { return nil }
        return Int(a - 48) * 10 + Int(b - 48)
    }

    private static func parseDigits(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Int? {
        guard a >= 48 && a <= 57,
              b >= 48 && b <= 57,
              c >= 48 && c <= 57,
              d >= 48 && d <= 57 else { return nil }
        return Int(a - 48) * 1000 + Int(b - 48) * 100 + Int(c - 48) * 10 + Int(d - 48)
    }

    private static let monthShortNames = ["", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let monthLongNames = ["", "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    private static let weekdayShortNames = ["", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let weekdayLongNames = ["", "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    private static let weekdayInitials = ["", "S", "M", "T", "W", "T", "F", "S"]

    private static let gregorianCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return cal
    }()
}
